import DashCore
import Foundation
import NotchCore

// What the Agents page draws, as plain values: the live model and the sample data both make these.

struct AgentsRow: Identifiable, Equatable {
    var id: String
    var name: String
    /// The repository, and who started it when that was another chat.
    var place: String
    var tone: DKTone
    var doing: String
    var times: AgentTimes
    /// How long its last finished request took, in seconds.
    var lastRequest: Double?
    var kids: [AgentsKid] = []
    /// How full the chat's memory is; nil when the app was not told.
    var memory: Int?
    var isCompacting = false
    var isTight = false
    var model: String?
    var controls = AgentsControls()
    var canOpen = true
    /// "Claude Code": files changed are known for these only.
    var agent = "Claude Code"
    var transcript: String?
    /// What it has in its hands in the picture (`StreetAct.works`), 2 writes.
    var work = 2
    /// The chat that started it.
    var parent: String?
    /// Automatic runs this chat started: they open under it and are no agents of yours.
    var runs: [AgentsRow] = []
    /// It is such a run itself.
    var isRun = false
    /// A run that is at work and has been quiet for too long.
    var isHanging = false

    static let kidsShown = 3
    static func mainHeight(_ big: Bool) -> CGFloat { big ? 50 : 38 }
    static func kidHeight(_ big: Bool) -> CGFloat { big ? 25 : 21 }
    static func kidsEnd(_ big: Bool) -> CGFloat { big ? 7 : 5 }
    /// Those drawn: what runs or failed, three at most until opened.
    func shownKids(open: Bool) -> [AgentsKid] { open ? kids : Array(kids.filter { $0.tone != .done }.prefix(Self.kidsShown)) }
    /// Its helpers' lines, and the one that says how many more there are; `doing` is the room for what each does.
    func lines(open: Bool, doing: CGFloat, big: Bool) -> [CGFloat] {
        let one = Self.kidHeight(big)
        return shownKids(open: open).map { DKFit.width($0.doing, 12, .regular) > doing ? one + 14 : one } + (moreKids(open: open) == nil ? [] : [one])
    }
    func height(open: Bool, doing: CGFloat, big: Bool) -> CGFloat {
        guard !kids.isEmpty else { return Self.mainHeight(big) }
        return Self.mainHeight(big) + lines(open: open, doing: doing, big: big).reduce(0, +) + Self.kidsEnd(big)
    }
    /// The line that opens or closes the rest; nil when all are drawn anyway.
    func moreKids(open: Bool) -> String? {
        let hidden = kids.count - shownKids(open: false).count
        guard hidden > 0 else { return nil }
        if open { return "Show fewer" }
        let ended = kids.filter { $0.tone == .done }.count
        return ended == hidden ? "\(hidden) finished lately" : "\(hidden) more"
    }

    func matches(_ query: String) -> Bool {
        let words = RepoName.words(query)
        let all = ([name, place, doing, agent] + kids.flatMap { [$0.name, $0.doing] }).joined(separator: " ").lowercased()
        return words.allSatisfy { all.contains($0) }
    }
}

/// What can be asked of a running agent; the words and the rules are the notch's (`AgentControls`).
struct AgentsControls: Equatable {
    var canAsk = false, takesNote = false, quits = false
    var isPaused = false, isStopping = false, hasNote = false, trouble = false
}

enum AgentsFilter: String, CaseIterable, Hashable {
    case waiting, failed, running, finished, idle
    /// As the rows say it: a chat that failed was "Stopped by an error".
    var word: String { self == .failed ? "stopped" : rawValue }
    var tone: DKTone { switch self { case .waiting: .waiting; case .failed: .failed; case .running: .working; case .finished: .done; case .idle: .idle } }
}

struct AgentsSnapshot: Equatable {
    var rows: [AgentsRow] = []
    var helpers = 0, background = 0
    var source: DKSource = .fresh
    /// The automatic runs that stand under no chat here: one closed row at the end. In no count.
    var automatic: [AgentsRow] = []
    /// How many of them a chat of yours started that is not open now.
    var ofEnded = 0

    var isEmpty: Bool { rows.isEmpty && automatic.isEmpty }
    func row(_ id: String?) -> AgentsRow? {
        guard let id else { return nil }
        return rows.first { $0.id == id } ?? automatic.first { $0.id == id } ?? rows.lazy.flatMap(\.runs).first { $0.id == id }
    }
    func count(_ f: AgentsFilter) -> Int { rows.reduce(0) { $0 + ($1.tone == f.tone ? 1 : 0) } }

    /// Waiting longest first, then failed, running (the newest request first), finished lately, the rest.
    static func before(_ a: AgentsRow, _ b: AgentsRow) -> Bool {
        func rank(_ t: DKTone) -> Int { switch t { case .waiting: 0; case .failed: 1; case .working: 2; case .done: 3; case .idle: 4 } }
        if rank(a.tone) != rank(b.tone) { return rank(a.tone) < rank(b.tone) }
        switch a.tone {
        case .waiting: return (a.times.step ?? .infinity, a.id) < (b.times.step ?? .infinity, b.id)
        case .working: return (a.times.chat, a.id) < (b.times.chat, b.id)
        default: return (-(a.times.ended ?? 0), a.id) < (-(b.times.ended ?? 0), b.id)
        }
    }

    /// The chat the side panel shows until one is picked: a running one, since the card above has the waiting one.
    var first: String? { (rows.first { $0.tone == .working } ?? rows.first)?.id }

    var helpersLine: String? {
        let p = [helpers == 0 ? nil : helpers == 1 ? "1 helper" : "\(helpers) helpers", background == 0 ? nil : background == 1 ? "1 background task" : "\(background) background tasks"].compactMap { $0 }
        return p.isEmpty ? nil : p.joined(separator: ", ")
    }
}

// MARK: The side panel

struct AgentsStep: Identifiable, Equatable {
    var id: String, start: Double, end: Double?, text: String, tone: DKTone
}

struct AgentsRequest: Identifiable, Equatable { var id: String, start: Double, end: Double?, title: String, tone: DKTone }

/// One chat's day.
struct AgentsDetail: Equatable {
    /// The day's history: read, being read, or none for this chat.
    enum History: Equatable { case reading, known, none }
    var id: String
    var history: History = .reading
    var request: AgentsRequest?
    var steps: [AgentsStep] = []
    /// Newest first.
    var earlier: [AgentsRequest] = []
    var count = 0
    var since: Double?

    static func make(_ row: AgentsRow, lane: DayLane?, isLoaded: Bool) -> AgentsDetail {
        guard let lane, let last = lane.requests.last else { return AgentsDetail(id: row.id, history: isLoaded ? .none : .reading) }
        var d = AgentsDetail(id: row.id, history: .known, count: lane.requests.count, since: lane.requests.first?.start)
        func request(_ r: DayRequest) -> AgentsRequest {
            AgentsRequest(id: r.id, start: r.start, end: r.end, title: r.title, tone: r.end == nil ? .working : r.outcome == .failed ? .failed : r.outcome == .stopped ? .idle : .done)
        }
        // The state file is a moment ahead of the history: a request it calls over is over.
        let idle = row.tone == .done || row.tone == .failed || row.tone == .idle
        var now = request(last)
        if idle, now.end == nil { now.end = row.times.ended; now.tone = row.tone }
        d.request = now
        d.earlier = lane.requests.dropLast().reversed().map(request)
        let end = now.end
        d.steps = last.steps.map { s in
            let over = s.end ?? end
            return AgentsStep(id: s.id, start: s.start, end: over, text: s.phrase ?? "Other work", tone: over == nil ? .working : s.outcome == .failed ? .failed : .done)
        } + last.waits.enumerated().map { i, w in
            let over = w.end ?? end
            return AgentsStep(id: "wait-\(i)", start: w.start, end: over, text: over == nil ? "Waiting for you" : "Waited for you", tone: over == nil ? .waiting : .idle)
        }
        // A step that is open while the chat waits is not going on.
        if let wait = d.steps.first(where: { $0.tone == .waiting }) {
            for i in d.steps.indices where d.steps[i].tone == .working { d.steps[i].end = max(d.steps[i].start, wait.start); d.steps[i].tone = .done }
        }
        d.steps.sort { ($0.start, $0.id) < ($1.start, $1.id) }
        // The same work twice in a row, seconds apart, is one line.
        d.steps = d.steps.reduce(into: []) { out, s in
            if let p = out.last, p.text == s.text, p.tone == .done, s.tone == .done || s.tone == .working, let e = p.end, s.start - e < 60 { out[out.count - 1].end = s.end; out[out.count - 1].tone = s.tone } else { out.append(s) }
        }
        return d
    }

    /// "Mobile app, 5 requests since 10:20 AM".
    func line(_ place: String, clock: (Double) -> String = DKSource.clock) -> String {
        guard history == .known, let since else { return place }
        return "\(place), \(count == 1 ? "1 request" : "\(count) requests") since \(clock(since))"
    }
}

// MARK: What waits for you

/// One thing the card at the top asks. A prompt the app can answer has its pending item; else the chat is opened.
struct AgentsAsk: Identifiable, Equatable {
    var id: String
    var session: String
    var chat: String
    var since: Double
    var pending: ApprovalCenter.Pending?
    /// Claude's own words for the command.
    var plain: String?
    var reason: String?
    var fromHelper = false

    var questions: [ApprovalRequest.Question] { pending?.request.allQuestions ?? [] }
    var isPlan: Bool { pending?.request.tool == "ExitPlanMode" }
    /// A question with one answer: its options can be the buttons.
    var isOneClick: Bool { questions.count == 1 && !questions[0].multiSelect }
    var allowsSession: Bool { pending.map { !$0.request.sessionRules.isEmpty && $0.request.askRule == nil } ?? false }

    var title: String {
        guard let r = pending?.request else { return "\(chat) waits for you" }
        if isPlan { return "The plan is ready" }
        if questions.count > 1 { return "\(questions.count) questions" }
        if let q = questions.first { return q.text }
        if let server = r.server { return "Use \(ToolNow(id: "", name: r.tool, server: server, since: 0).shortName) from \(server)?" }
        if let plain, !plain.isEmpty { return plain.trimmingCharacters(in: CharacterSet(charactersIn: ".?! ")) + "?" }
        let file = r.detail.split(separator: "/").last.map(String.init) ?? r.detail
        switch r.tool {
        case "Bash": return "Run this command?"
        case "Edit", "MultiEdit", "NotebookEdit": return "Change \(file)?"
        case "Write": return "Write \(file)?"
        case "Read": return "Read \(file)?"
        case "WebFetch": return "Open this web page?"
        case "WebSearch": return "Search the web?"
        default: return "Use \(r.tool)?"
        }
    }
    func line(now: Double) -> String {
        let words = (fromHelper ? "asked by a helper, " : "") + "waiting \(AgentsWords.length(now - since))"
        return pending == nil ? words.prefix(1).uppercased() + words.dropFirst() : chat + ", " + words
    }
    /// What a prompt acts on, letter by letter; nil when the title has all of it.
    var detail: String? {
        guard let r = pending?.request, questions.isEmpty, !isPlan, !r.detail.isEmpty, r.detail != r.tool else { return nil }
        return r.detail
    }
}
