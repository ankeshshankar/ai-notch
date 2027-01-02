import Foundation

/// Turns a chat's events (its log's and its transcript's together) into its requests. The two may tell of the same
/// thing twice: a step is matched by its id, a request by its time, and the first word on how something ended stands.
public struct DayFold {
    struct Call {
        var id: String, kind: DayStepKind, phrase: String?, tool: String?
        var start: Double, end: Double? = nil, outcome: DayOutcome? = nil
    }

    struct Wait {
        var start: Double, end: Double? = nil, reason: String?, tool: String?, agent: String?
        /// The call its prompt was for, when known: the wait ends when the call begins to run, or ends.
        var call: String?
    }

    struct Request {
        var id: String, title: String?, start: Double, end: Double? = nil, outcome: DayOutcome? = nil
        var calls: [Call] = [], waits: [Wait] = []
        /// A slash command from the transcript: dropped if nothing came of it (`/clear` is no work).
        var isWeak = false
        /// The last time anything of it was heard.
        var heard: Double
    }

    /// Work that goes on by itself within this long of the turn's end is the same request; later it is a bar of its own.
    static let rejoin: Double = 600
    /// Two sources' word of one prompt are at most this far apart.
    static let samePrompt: Double = 5

    var requests: [Request] = []
    /// When recording by the hook began, if it did.
    public private(set) var recordedSince: Double?
    /// How the chat was started, as SessionState.entrypoint has it.
    public private(set) var source: String?
    public private(set) var repository: String?
    public private(set) var name: String?
    public private(set) var isHidden = false
    /// Who started it, when that is known, and which chat did.
    public private(set) var starter: Starter?
    public private(set) var parent: String?
    /// The last word on it counts: a run that you went on with by hand is yours, whatever it began as.
    public var isAutomatic: Bool { starter.map { $0 != .person } ?? (source?.hasPrefix("sdk") == true) }
    /// The first thing heard was not a request: the one it belongs to began earlier than what was read.
    public private(set) var beganEarlier = false
    /// Where each call is: request and position.
    private var place: [String: (Int, Int)] = [:]

    /// The log's and the transcript's events together. From where the hook began to record, its waits are the true ones and the
    /// transcript's are left out; the transcript still tells when the call behind a prompt began to run.
    public init(log: [DayEvent], transcript: [DayEvent]) {
        let since = log.lazy.filter { $0.k == .header }.map(\.t).min() ?? .infinity
        self.init(log + transcript.filter { $0.k != .wait || $0.t < since })
    }

    public init(_ events: [DayEvent]) {
        // Sorted by time, ties kept in the order they were written.
        for (_, event) in events.enumerated().sorted(by: { ($0.element.t, $0.offset) < ($1.element.t, $1.offset) }) { take(event) }
        requests.removeAll { $0.isWeak && $0.calls.isEmpty && $0.waits.isEmpty }
    }

    private var hasRunningAgents: Bool { requests.contains { $0.calls.contains { $0.kind == .agent && $0.end == nil } } }

    private mutating func take(_ e: DayEvent) {
        switch e.k {
        case .header: recordedSince = min(recordedSince ?? e.t, e.t); source = e.tool ?? source; return
        case .name: if let text = e.text { name = text }; return
        case .hidden: isHidden = true; return
        case .started:
            starter = e.tool.flatMap(Starter.init) ?? starter
            // A chat that is not named may be the one named before; a script is none.
            parent = e.id ?? (e.tool == Starter.script.rawValue ? nil : parent)
            return
        case .request:
            if let repo = e.repo { repository = repo }
            if let last = requests.last, e.t - last.start <= Self.samePrompt, last.calls.isEmpty, last.title == e.text || e.t - last.start < 1 {
                if last.title == nil { requests[requests.count - 1].title = e.text }
                requests[requests.count - 1].isWeak = last.isWeak && e.tool == "command"
                return
            }
            if let last = requests.indices.last, requests[last].end == nil {
                if e.tool == "queued" {
                    // You wrote while it still worked: its calls run on, and how the earlier request ended nobody said.
                    requests[last].end = e.t
                } else {
                    // Nothing told of its end: it is over since it was last heard, and how it ended is not known.
                    endMain(at: requests[last].heard, outcome: nil, callsAs: nil, keepAgents: true)
                }
            }
            requests.append(Request(id: e.id ?? "r\(Int(e.t * 1000))", title: e.text, start: e.t, isWeak: e.tool == "command", heard: e.t))
        case .carryOn:
            if let repo = e.repo { repository = repo }
            goOn(at: e.t)
        case .step:
            guard let id = e.id, place[id] == nil else { return }
            if e.kind != .agent || requests.isEmpty { goOn(at: e.t) }
            add(Call(id: id, kind: e.kind ?? .other, phrase: e.text, tool: e.tool, start: e.t))
        case .stepEnd:
            if let id = e.id, let (r, c) = place[id] {
                // An end taken for granted gives way to the one that is told.
                guard requests[r].calls[c].end == nil || requests[r].calls[c].outcome == nil else { return }
                requests[r].calls[c].end = max(e.t, requests[r].calls[c].start)
                requests[r].calls[c].outcome = e.outcome
                requests[r].heard = max(requests[r].heard, e.t)
                closeWaits(at: e.t) { $0.call == id }
                if let ran = e.ran { cutWaits(of: id, at: ran) }
            } else if let id = e.id, let ran = e.ran {
                // Only its end was told, with how long it took.
                goOn(at: min(ran, e.t))
                var start = min(ran, e.t)
                if let last = requests.last { start = max(start, last.start) }
                add(Call(id: id, kind: e.kind ?? .other, phrase: e.text, tool: e.tool, start: start, end: max(e.t, start), outcome: e.outcome))
            }
        case .wait:
            // The transcript names the call it is on, a hook its tool: the last open call of that tool.
            var call = e.agent == nil && e.id.map { place[$0] != nil } == true ? e.id : nil
            if call == nil, e.agent == nil, let tool = e.tool { call = requests.last?.calls.last { $0.tool == tool && $0.end == nil }?.id }
            if requests.isEmpty { goOn(at: e.t) }
            let last = requests.count - 1
            // A prompt raises two events (the call, then its permission request): one wait, from its first moment.
            if requests[last].waits.contains(where: { $0.end == nil && $0.agent == e.agent && $0.tool == e.tool && $0.reason == e.text }) { return }
            requests[last].waits.append(Wait(start: e.t, reason: e.text, tool: e.tool, agent: e.agent, call: call))
            requests[last].heard = max(requests[last].heard, e.t)
        case .waitEnd:
            if let id = e.id { cutWaits(of: id, at: e.t); closeWaits(at: e.t) { $0.call == id } }
            else { closeWaits(at: e.t) { $0.agent == e.agent && $0.tool == e.tool && $0.reason == e.text } }
        case .turnEnd: endMain(at: e.t, outcome: e.outcome, callsAs: .stopped, keepAgents: true)
        case .interrupt: endMain(at: e.t, outcome: .stopped, callsAs: .stopped, keepAgents: true)
        case .closed: endMain(at: e.t, outcome: .stopped, callsAs: .stopped, keepAgents: false)
        case .opened:
            // A chat opened again while its last request looks open: its process died without a word. It ended when last heard.
            if let last = requests.last { endMain(at: last.heard, outcome: .stopped, callsAs: .stopped, keepAgents: false) }
        }
        if let last = requests.indices.last, e.t > requests[last].heard, e.k == .step || e.k == .carryOn { requests[last].heard = e.t }
    }

    private mutating func add(_ call: Call) {
        let r = requests.count - 1
        guard r >= 0 else { return }
        place[call.id] = (r, requests[r].calls.count)
        requests[r].calls.append(call)
        requests[r].heard = max(requests[r].heard, call.end ?? call.start)
    }

    /// Work without a new prompt: the last request goes on, or a new bar with its name begins after a long pause.
    private mutating func goOn(at time: Double) {
        guard let last = requests.last else {
            beganEarlier = true
            requests.append(Request(id: "r\(Int(time * 1000))", title: nil, start: time, heard: time))
            return
        }
        guard let end = last.end else { return }
        // A late line of work done before the end changes nothing.
        guard time > end else { return }
        // A background agent's end is part of it: its report comes right after.
        let quiet = max(end, last.calls.compactMap(\.end).max() ?? end)
        if time - quiet <= Self.rejoin || hasRunningAgents {
            requests[requests.count - 1].end = nil
            requests[requests.count - 1].outcome = nil
        } else {
            requests.append(Request(id: "r\(Int(time * 1000))", title: nil, start: time, heard: time))
        }
    }

    /// Ends the last request, if it is open, with what the main thread still ran. `keepAgents`: background agents go on.
    private mutating func endMain(at time: Double, outcome: DayOutcome?, callsAs: DayOutcome?, keepAgents: Bool) {
        for r in requests.indices {
            for c in requests[r].calls.indices where requests[r].calls[c].end == nil && !(keepAgents && requests[r].calls[c].kind == .agent) {
                requests[r].calls[c].end = max(time, requests[r].calls[c].start)
                requests[r].calls[c].outcome = callsAs
            }
        }
        closeWaits(at: time) { $0.agent == nil || !keepAgents }
        guard let last = requests.indices.last, requests[last].end == nil else { return }
        requests[last].end = max(time, requests[last].start)
        requests[last].outcome = outcome
        requests[last].heard = max(requests[last].heard, time)
    }

    private mutating func closeWaits(at time: Double, where match: (Wait) -> Bool) {
        for r in requests.indices {
            for w in requests[r].waits.indices where requests[r].waits[w].end == nil && match(requests[r].waits[w]) {
                requests[r].waits[w].end = max(time, requests[r].waits[w].start)
            }
        }
    }

    /// The call began to run at `time`: its prompt was answered no later than that.
    private mutating func cutWaits(of call: String, at time: Double) {
        for r in requests.indices {
            for w in requests[r].waits.indices where requests[r].waits[w].call == call && time > requests[r].waits[w].start {
                requests[r].waits[w].end = min(requests[r].waits[w].end ?? time, time)
            }
        }
    }

    // MARK: The lane

    /// From when every wait of the chat is on record; nil when it is not (Cursor's hooks tell of no waits).
    public var waitsSince: Double? { source == "cursor-agent" ? nil : recordedSince }

    /// The last time anything was heard.
    public var lastHeard: Double { requests.last?.heard ?? 0 }

    /// Subagents the notch no longer sees running have ended, though nothing told of it.
    public mutating func keepOnly(agents running: Set<String>) {
        for r in requests.indices {
            for c in requests[r].calls.indices where requests[r].calls[c].kind == .agent && requests[r].calls[c].end == nil && !running.contains(requests[r].calls[c].id) {
                requests[r].calls[c].end = max(requests[r].heard, requests[r].calls[c].start)
                requests[r].calls[c].outcome = .stopped
            }
        }
    }

    /// The chat's requests. Its waits are marked complete by whoever cuts it to a time. `isLive`: a turn runs now, or an agent does, so what is open stays open; otherwise it ended when last
    /// heard of (`endedAt`: an end the notch knows of), and nothing is drawn as still going.
    public func lane(id: String, title: String?, repository known: String?, isLive: Bool, endedAt: Double? = nil, now: Double) -> DayLane {
        var fold = self
        if !isLive, let last = fold.requests.last {
            let time = max(last.heard, endedAt ?? 0)
            fold.endMain(at: time, outcome: .stopped, callsAs: .stopped, keepAgents: false)
        }
        var out: [DayRequest] = [], title = title
        for (i, r) in fold.requests.enumerated() {
            let steps = Self.joined(r.calls.filter { $0.kind != .ask }, over: (r.end ?? now) - r.start, now: now)
            var end = r.end, outcome = r.outcome
            // The last request goes on while an agent it started runs, though the turn is over; it ended with the last of them.
            if i == fold.requests.count - 1, end != nil {
                if r.calls.contains(where: { $0.kind == .agent && $0.end == nil }) { end = nil; outcome = nil }
                else if let last = r.calls.compactMap(\.end).max(), last > end! { end = last }
            }
            let name = r.title ?? out.last?.title ?? (beganEarlier ? "Earlier request" : "Short message")
            if title == nil { title = r.title }
            out.append(DayRequest(id: r.id, title: name, start: r.start, end: end, outcome: outcome, steps: steps,
                                  waits: Self.union(r.waits)))
        }
        return DayLane(id: id, title: title ?? known ?? repository ?? "Chat", repository: known ?? repository, waitsAreComplete: false, requests: out, isAutomatic: isAutomatic, parent: parent)
    }

    /// Waits of several threads at once, as the times the chat had at least one.
    static func union(_ waits: [Wait]) -> [DayWait] {
        var out: [DayWait] = []
        for wait in waits.sorted(by: { $0.start < $1.start }) {
            if let end = wait.end, end - wait.start < 0.5 { continue }
            if let last = out.last, last.end == nil || wait.start <= last.end! {
                if let end = last.end { out[out.count - 1].end = wait.end.map { max($0, end) } }
            } else {
                out.append(DayWait(start: wait.start, end: wait.end, reason: wait.reason))
            }
        }
        return out
    }

    /// At most this many steps for each hour of a request.
    static let stepsPerHour = 6

    /// Neighbouring steps joined until an hour is readable: first those of one sort, then the shortest into the
    /// neighbour it costs least to join. A joined step begins with its first call and ends with its last.
    static func joined(_ calls: [Call], over seconds: Double, now: Double) -> [DayStep] {
        struct Group {
            var id: String, start: Double, end: Double?, outcome: DayOutcome?
            /// Time spent on each sort, and under each phrase heard for it.
            var time: [DayStepKind: Double], phrases: [DayStepKind: [String?: Double]]
            var kind: DayStepKind {
                // What says nothing, or only plans, gives way to anything else.
                func weight(_ k: DayStepKind) -> Double { k == .other || k == .plan ? time[k]! / 1000 : time[k]! }
                return time.keys.max { (weight($0), $1.rawValue) < (weight($1), $0.rawValue) } ?? .other
            }
            var busy: Double { time.values.reduce(0, +) }
            mutating func join(_ b: Group) {
                end = end == nil || b.end == nil ? nil : max(end!, b.end!)
                time.merge(b.time, uniquingKeysWith: +)
                phrases.merge(b.phrases) { $0.merging($1, uniquingKeysWith: +) }
                outcome = end == nil ? nil : b.outcome ?? outcome
            }
        }
        var groups: [Group] = []
        for call in calls.sorted(by: { $0.start < $1.start }) {
            // Never 0, so a call too short to time still counts for its sort.
            let took = max((call.end ?? now) - call.start, 0.01)
            let one = Group(id: call.id, start: call.start, end: call.end, outcome: call.outcome, time: [call.kind: took], phrases: [call.kind: [call.phrase: took]])
            groups.append(one)
        }
        func joinSame() {
            var out: [Group] = []
            for group in groups {
                if let last = out.last, last.kind == group.kind, group.start - (last.end ?? group.start) < 300 { out[out.count - 1].join(group) } else { out.append(group) }
            }
            groups = out
        }
        joinSame()
        let limit = stepsPerHour * max(1, Int((seconds / 3600).rounded()))
        while groups.count > limit {
            var best = 0, least = Double.infinity
            for i in 0..<(groups.count - 1) {
                let a = groups[i], b = groups[i + 1]
                // What still runs keeps its own words for as long as it runs.
                if a.kind != b.kind, a.end == nil || b.end == nil { continue }
                let cost = min(a.busy, b.busy) * (a.kind == b.kind ? 0.1 : 1) + max(0, b.start - (a.end ?? b.start))
                if cost < least { least = cost; best = i }
            }
            if least == .infinity { break }
            groups[best].join(groups[best + 1])
            groups.remove(at: best + 1)
        }
        joinSame()
        return groups.map { g in
            let kind = g.kind, said = g.phrases[kind] ?? [:]
            // One phrase for all of them, else the sort's own words, else what took longest of what has words.
            let phrase = said.count == 1 ? said.first!.key : kind.phrase ?? said.filter { $0.key != nil }.max { ($0.value, $1.key!) < ($1.value, $0.key!) }?.key
            return DayStep(id: g.id, phrase: phrase, start: g.start, end: g.end, outcome: g.outcome)
        }
    }
}
