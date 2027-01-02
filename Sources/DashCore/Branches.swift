import Foundation
import NotchCore

/// One line of the Branches map: the chat itself, or an agent started by it or by another agent.
public struct BranchAgent: Equatable, Identifiable, Sendable {
    public enum Outcome: Sendable { case finished, failed, stopped }

    /// A command that goes on by itself after its call came back.
    public struct Work: Equatable, Sendable {
        public var what: String, from: Double, to: Double?
        public init(what: String, from: Double, to: Double? = nil) { self.what = what; self.from = from; self.to = to }
    }
    /// It stands still until you answer.
    public struct Ask: Equatable, Sendable {
        /// What you said, in your words where they are known. `unknown`: it went on, and nothing says how you answered.
        public enum Answer: Equatable, Sendable { case yes(String?), no(String?), pick(String?), closed, unknown }
        /// How an answered one is marked on the line.
        public enum Mark: Sendable { case tick, cross, dot }

        public var text: String, from: Double, to: Double?
        public var answer: Answer
        public init(text: String, from: Double, to: Double? = nil, answer: Answer = .unknown) { self.text = text; self.from = from; self.to = to; self.answer = answer }

        public func isOpen(at t: Double) -> Bool { from <= t && (to ?? .infinity) > t }
        public func isAnswered(at t: Double) -> Bool { (to ?? .infinity) <= t }

        public var mark: Mark {
            switch answer { case .yes, .pick: .tick; case .no, .closed: .cross; case .unknown: .dot }
        }
        /// "Yes, change them", or the one word there is.
        public var words: String {
            switch answer { case .yes(let w): w ?? "Yes"; case .no(let w): w ?? "No"; case .pick(let w): w ?? "Answered"; case .closed: "Closed"; case .unknown: "Answered" }
        }
        /// Over the wait on the line: "Yes, 5 min".
        public var brief: String {
            let word = switch answer { case .yes: "Yes"; case .no: "No"; case .closed: "Closed"; case .pick, .unknown: "Answered" }
            return "\(word), \(BranchRun.length((to ?? from) - from))"
        }
        /// "You said \u{201C}Yes, change them\u{201D} after 5 min".
        public var said: String {
            let wait = (to ?? from) - from, after = wait < 60 ? "in under a minute" : "after \(BranchRun.length(wait))"
            return switch answer {
            case .yes(let w?), .no(let w?), .pick(let w?): "You said \u{201C}\(w)\u{201D} \(after)"
            case .yes: "You said yes \(after)"
            case .no: "You said no \(after)"
            case .pick: "You answered \(after)"
            case .closed: "You closed it \(after), without an answer"
            case .unknown: "Answered \(after). What you said is not known."
            }
        }

        /// What the log has of it.
        public static func answer(_ reply: AgentReply?) -> Answer {
            switch reply {
            case nil: return .unknown
            case .allowed: return .yes(nil)
            case .refused: return .no(nil)
            case .closed: return .closed
            case .said(let all):
                let words = all.joined(separator: ", ")
                guard all.count == 1 else { return .pick(words.isEmpty ? nil : words) }
                // "No, keep it" is a no; "No preference" is a choice.
                let first = words.lowercased().prefix(while: \.isLetter), next = words.dropFirst(first.count).first
                if first == "yes" { return .yes(words) }
                return first == "no" && (next == nil || next!.isPunctuation) ? .no(words) : .pick(words)
            }
        }
    }

    public var id: String
    /// Who started it; nil for the chat itself.
    public var parent: String?
    public var name: String
    public var task: String?
    public var model: String?
    /// What each of its replies cost, by time.
    public var spends: [AgentSpend] = []
    public var from: Double
    /// Nil while it is at work.
    public var to: Double?
    public var outcome: Outcome = .finished
    /// What it brought back, from its own closing message: a line, and more of it. Nil when it said nothing.
    public var result: String?
    public var resultMore: String?
    public var steps: [AgentStep]
    /// The newest sign of life, a step or not.
    public var last: Double?
    public var works: [Work] = []
    public var asks: [Ask] = []
    /// Only what the hook knows now: this tool keeps no log to read the history from.
    public var isPartial = false

    public init(id: String, parent: String?, name: String, task: String? = nil, model: String? = nil, from: Double, to: Double? = nil,
                result: String? = nil, resultMore: String? = nil, steps: [AgentStep] = [], last: Double? = nil) {
        self.id = id; self.parent = parent; self.name = name; self.task = task; self.model = model; self.from = from; self.to = to
        self.result = result; self.resultMore = resultMore; self.steps = steps; self.last = last
    }

    /// "Finished" when it brought nothing back in words.
    public var resultWords: String {
        switch outcome {
        case .finished: result ?? "Finished"
        case .failed: "Ended with an error"
        case .stopped: "Stopped"
        }
    }
}

/// What something cost up to a moment, as far as it is known. Never "$0": nothing known is said so.
public struct BranchMoney: Equatable, Sendable {
    public var sum = 0.0
    /// Agents whose cost is not known, or only in part.
    public var missing = 0
    public init(sum: Double = 0, missing: Int = 0) { self.sum = sum; self.missing = missing }

    public var isKnown: Bool { sum > 0 }
    /// "$2.40", "at least $2.40"; nil when nothing is known.
    public var words: String? { isKnown ? (missing > 0 ? "at least " : "") + Self.dollars(sum) : nil }

    public static func dollars(_ v: Double) -> String {
        // As the usage page writes it: no cents from a thousand on.
        if v >= 999.995 { let n = Int(v.rounded()); return "$\(n / 1000),\(String(n % 1000 + 1000).dropFirst())" }
        return String(format: "$%.2f", max(0.01, v))
    }
    public static func + (a: BranchMoney, b: BranchMoney) -> BranchMoney { .init(sum: a.sum + b.sum, missing: a.missing + b.missing) }
}

public struct BranchState: Equatable, Sendable {
    public enum Kind: String, Sendable, CaseIterable { case you, stuck, working, waiting, done }
    public var kind: Kind
    /// "Needs you for 2 min".
    public var word: String
    /// The line under the name.
    public var line: String
}

/// A chat and its agents, as they were at any moment of the run. Pure: every question takes the time it is asked for.
public struct BranchRun: Equatable, Sendable {
    public static let chat = "chat"
    /// Quiet this long, with nothing running, looks stuck.
    public static let stuckAfter: Double = 600
    /// A finished agent folds into a tick on its parent's line this long after its end.
    public static let foldAfter: Double = 480
    /// A command that runs this long is told with its time.
    public static let longCommand: Double = 60

    public var agents: [String: BranchAgent]
    public var start: Double
    private let children: [String: [String]]

    public init(_ all: [BranchAgent], start: Double? = nil) {
        var agents = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        // An agent whose starter is not here hangs on the chat, and so does one caught in a circle.
        for id in agents.keys where id != Self.chat {
            var seen: Set<String> = [id], up = agents[id]?.parent
            while let p = up, p != Self.chat, agents[p] != nil, seen.insert(p).inserted { up = agents[p]?.parent }
            if up != Self.chat { agents[id]?.parent = Self.chat }
        }
        self.agents = agents
        self.start = start ?? agents.values.map(\.from).min() ?? 0
        children = Dictionary(grouping: agents.values.filter { $0.parent != nil }, by: { $0.parent ?? "" })
            .mapValues { $0.sorted { ($0.from, $0.id) < ($1.from, $1.id) }.map(\.id) }
    }

    public static func == (a: BranchRun, b: BranchRun) -> Bool { a.start == b.start && a.agents == b.agents }

    // MARK: At a moment

    public func isOn(_ id: String, at t: Double) -> Bool { agents[id].map { id == Self.chat || $0.from <= t } ?? false }
    public func isLive(_ id: String, at t: Double) -> Bool { isOn(id, at: t) && (agents[id]?.to ?? .infinity) > t }
    public func kids(of id: String, at t: Double) -> [String] { (children[id] ?? []).filter { isOn($0, at: t) } }
    /// Every agent there at a moment, oldest first, without the chat.
    public func on(at t: Double) -> [String] { agents.values.filter { $0.id != Self.chat && isOn($0.id, at: t) }.sorted { ($0.from, $0.id) < ($1.from, $1.id) }.map(\.id) }

    public func steps(of id: String, at t: Double) -> ArraySlice<AgentStep> {
        guard let steps = agents[id]?.steps else { return [] }
        return steps[..<Self.count(steps, upTo: t)]
    }

    /// How many steps began by then: they are in time order.
    static func count(_ steps: [AgentStep], upTo t: Double) -> Int {
        var low = 0, high = steps.count
        while low < high { let mid = (low + high) / 2; if steps[mid].at <= t { low = mid + 1 } else { high = mid } }
        return low
    }

    /// The last sign of life by then: a step's start or end, or a line it wrote.
    public func lastSign(of id: String, at t: Double) -> Double {
        guard let a = agents[id] else { return t }
        var last = a.from
        for step in steps(of: id, at: t).suffix(12) { last = max(last, step.at, step.end.map { $0 <= t ? $0 : step.at } ?? step.at) }
        if let sign = a.last, sign <= t { last = max(last, sign) }
        for ask in a.asks { if let to = ask.to, to <= t { last = max(last, to) } }
        for work in a.works { if let to = work.to, to <= t { last = max(last, to) } }
        return last
    }

    /// The command that runs at that moment, in its call or behind it.
    public func running(_ id: String, at t: Double) -> (what: String, since: Double)? {
        guard let a = agents[id] else { return nil }
        if let step = steps(of: id, at: t).suffix(12).last(where: { $0.sort == .run && $0.isOpen(at: t) }) { return (step.doing, step.at) }
        return a.works.last { $0.from <= t && ($0.to ?? .infinity) > t }.map { ($0.what, $0.from) }
    }

    public func state(of id: String, at t: Double) -> BranchState {
        guard let a = agents[id] else { return .init(kind: .done, word: "Finished", line: "") }
        if let ask = a.asks.last(where: { $0.isOpen(at: t) }) {
            return .init(kind: .you, word: "Needs you for \(Self.length(t - ask.from))", line: ask.text)
        }
        let kids = kids(of: id, at: t), busy = kids.filter { isLive($0, at: t) }
        let isOver = !isLive(id, at: t)
        if isOver, id != Self.chat { return .init(kind: .done, word: a.outcome == .finished ? "Finished" : a.resultWords, line: a.resultWords) }
        let steps = steps(of: id, at: t), open = steps.suffix(12).last { $0.isOpen(at: t) && $0.sort != .other }
        if !isOver, let open, open.sort != .run || t - open.at < Self.longCommand, t - open.at < Self.stuckAfter {
            return .init(kind: .working, word: "Working", line: open.doing)
        }
        if let run = running(id, at: t), !isOver || busy.isEmpty {
            let age = t - run.since
            return .init(kind: .working, word: "Working", line: age < Self.longCommand ? run.what : "\(run.what) for \(Self.length(age))")
        }
        let quiet = t - lastSign(of: id, at: t)
        if !busy.isEmpty, isOver || quiet > 90 || open == nil && id != Self.chat {
            if id == Self.chat, let back = kids.last(where: { !isLive($0, at: t) && t - (agents[$0]?.to ?? 0) < 60 }), !isOver {
                return .init(kind: .working, word: "Working", line: "Reading what \(agents[back]?.name ?? "it") did")
            }
            let who = busy.count == 1 ? agents[busy[0]]?.name ?? "an agent" : "\(busy.count) agents"
            return .init(kind: .waiting, word: "Waiting", line: "Waiting for \(who)")
        }
        if isOver { return .init(kind: .done, word: "Finished", line: "Finished its turn") }
        if quiet >= Self.stuckAfter {
            let when = steps.last.map { ", last step \(Self.clock($0.at))" } ?? ""
            return .init(kind: .stuck, word: "Looks stuck, quiet for \(Self.length(quiet))", line: "Quiet for \(Self.length(quiet))\(when)")
        }
        return .init(kind: .working, word: "Working", line: steps.last?.did ?? "Just started")
    }

    /// Why it looks stuck, from what is known and no more.
    public func whyStuck(_ id: String, at t: Double) -> String {
        guard let last = steps(of: id, at: t).last else { return "It took no step since it started. No build, test or command is running." }
        let what = last.isOpen(at: t) ? "That one, \u{201C}\(last.doing)\u{201D}, never came back." : "That one was \u{201C}\(last.did)\u{201D}."
        return "No step since \(Self.clock(last.at)). \(what) No build, test or command is running."
    }

    public func counts(at t: Double) -> [BranchState.Kind: Int] {
        var out: [BranchState.Kind: Int] = [:]
        for id in on(at: t) { out[Self.group(state(of: id, at: t).kind), default: 0] += 1 }
        return out
    }

    /// An agent that waits for its helper is still at work.
    public static func group(_ kind: BranchState.Kind) -> BranchState.Kind { kind == .waiting ? .working : kind }

    // MARK: Cost

    /// An agent's own cost up to a moment, without its helpers'.
    public func money(of id: String, at t: Double) -> BranchMoney {
        var out = BranchMoney(), hasUnknown = false
        for spend in agents[id]?.spends ?? [] {
            guard spend.at <= t else { break }
            if let cost = spend.cost { out.sum += cost } else { hasUnknown = true }
        }
        if hasUnknown || !out.isKnown { out.missing = 1 }
        return out
    }
    /// The whole run's: the chat and every agent there by then, each once.
    public func money(at t: Double) -> BranchMoney { ([Self.chat] + on(at: t)).filter { agents[$0] != nil }.map { money(of: $0, at: t) }.reduce(BranchMoney(), +) }
    /// It wrote with a model that has no price here.
    public func hasNoPrice(_ id: String, at t: Double) -> Bool { agents[id]?.spends.contains { $0.at <= t && $0.cost == nil } ?? false }

    /// Everyone below an agent by then, its helpers' helpers too, the newest first.
    public func helpers(of id: String, at t: Double) -> [String] {
        var out: Set<String> = [], below = children[id] ?? []
        while let kid = below.popLast() { if isOn(kid, at: t), out.insert(kid).inserted { below += children[kid] ?? [] } }
        return out.sorted { (agents[$0]?.from ?? 0, $0) > (agents[$1]?.from ?? 0, $1) }
    }

    /// An agent with everyone above and below it.
    public func family(of id: String) -> Set<String> {
        var out: Set<String> = [id], up = agents[id]?.parent, below = children[id] ?? []
        while let p = up, out.insert(p).inserted { up = agents[p]?.parent }
        while let kid = below.popLast() { if out.insert(kid).inserted { below += children[kid] ?? [] } }
        return out
    }

    // MARK: Folding

    /// Drawn with a line of its own: at work, ended lately, chosen, or with someone below who is. The others are ticks.
    public func isShown(_ id: String, at t: Double, all: Bool = false, selected: String? = nil) -> Bool {
        guard isOn(id, at: t), let a = agents[id] else { return false }
        guard id != Self.chat, let parent = a.parent else { return true }
        // Someone below it at work, at any depth, keeps it: that line begins on this one.
        func keeps(_ id: String) -> Bool {
            isLive(id, at: t) || t - (agents[id]?.to ?? 0) < Self.foldAfter || selected == id || (children[id] ?? []).contains { isOn($0, at: t) && keeps($0) }
        }
        let isChosenKid = selected != nil && selected != Self.chat && selected == parent
        return (all || keeps(id) || isChosenKid) && (parent == Self.chat || isShown(parent, at: t, all: all, selected: selected))
    }

    // MARK: Words

    public static func length(_ seconds: Double) -> String {
        let m = max(1, Int(seconds / 60))
        return m < 60 ? "\(m) min" : m % 60 == 0 || m >= 600 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }

    public static func clock(_ time: Double) -> String { ClockTime.at(time) }

    // MARK: Moments

    public struct Moment: Equatable, Sendable, Identifiable {
        public var at: Double, words: String, agent: String
        /// The lower, the sooner it is kept when there is no room for all.
        public var rank: Int
        public var id: String { "\(agent)-\(Int(at))-\(rank)" }
    }

    /// What really happened in the run, for the marks above the time line.
    public func moments(until now: Double) -> [Moment] {
        var out: [Moment] = []
        for a in agents.values {
            for ask in a.asks where ask.from >= start && ask.from <= now { out.append(Moment(at: ask.from, words: "\(a.name) asks you", agent: a.id, rank: ask.isOpen(at: now) ? 0 : 1)) }
            guard a.id != Self.chat else { continue }
            if let to = a.to, to <= now, to >= start {
                let end = a.outcome == .finished ? "done" : a.outcome == .failed ? "failed" : "stopped"
                out.append(Moment(at: to, words: "\(a.name) \(end)", agent: a.id, rank: a.parent == Self.chat ? 2 : 3))
            }
            if a.to == nil, state(of: a.id, at: now).kind == .stuck {
                out.append(Moment(at: lastSign(of: a.id, at: now), words: "\(a.name) goes quiet", agent: a.id, rank: 1))
            }
            if a.from > start { out.append(Moment(at: a.from, words: "\(a.name) starts", agent: a.id, rank: 5)) }
        }
        return out.sorted { ($0.at, $0.id) < ($1.at, $1.id) }
    }

    /// When somebody stood still for you.
    public func waits(until now: Double) -> [ClosedRange<Double>] {
        agents.values.flatMap { a in a.asks.filter { $0.from <= now && ($0.to ?? now) >= start }.map { max(start, $0.from)...max(start, $0.from, min(now, $0.to ?? now)) } }.sorted { ($0.lowerBound, $0.upperBound) < ($1.lowerBound, $1.upperBound) }
    }
    /// Its questions that were answered by then, the oldest first.
    public func answered(_ id: String, at t: Double) -> [BranchAgent.Ask] { agents[id]?.asks.filter { $0.isAnswered(at: t) } ?? [] }

    /// The marks that fit side by side: the telling ones first. `width` is that of a mark's words, `x` its place; words
    /// may stand `slack` beside it to clear a neighbour.
    public static func fitting(_ moments: [Moment], x: (Double) -> Double, width: (String) -> Double, within: ClosedRange<Double>, gap: Double = 14, slack: Double = 0) -> [(moment: Moment, x: Double)] {
        var kept: [(moment: Moment, x: Double, half: Double)] = []
        for m in moments.sorted(by: { ($0.rank, -$0.at) < ($1.rank, -$1.at) }) {
            let half = width(m.words) / 2, wish = min(max(x(m.at), within.lowerBound + half), within.upperBound - half)
            guard within.upperBound - within.lowerBound >= half * 2 else { continue }
            func isFree(_ at: Double) -> Bool { at >= within.lowerBound + half - 0.01 && at <= within.upperBound - half + 0.01 && !kept.contains { abs($0.x - at) < $0.half + half + gap - 0.01 } }
            // Its own place, or the nearest one right beside a neighbour.
            var places = [wish]
            if slack > 0 {
                var beside: [Double] = []
                for k in kept { let apart = k.half + half + gap; beside += [k.x - apart, k.x + apart] }
                places += beside.filter { abs($0 - wish) <= slack }.sorted { abs($0 - wish) < abs($1 - wish) }
            }
            guard let at = places.first(where: isFree) else { continue }
            kept.append((m, at, half))
        }
        return kept.sorted { $0.x < $1.x }.map { ($0.moment, $0.x) }
    }
}

// MARK: - The rows out of sight

/// The names beside the map: which of them the edges of the list hide, and how a row goes there.
public struct BranchRows: Equatable, Sendable {
    /// Half of a row: its name and its state.
    public static let half = 20.0
    /// The middle of each row; of those that wait for you, and of those that look stuck.
    public var all: [Double], you: [Double], stuck: [Double], height: Double, room: Double
    /// Those much taller than a row, each with half its height: an edge may cut them, and the way to one leads to its top.
    public var tall: [Double: Double] = [:]
    public init(all: [Double], you: [Double], stuck: [Double], height: Double, room: Double) { self.all = all; self.you = you; self.stuck = stuck; self.height = height; self.room = room }

    /// What one edge hides: the most telling sort of it alone.
    public struct Beyond: Equatable, Sendable {
        public enum Sort: Sendable { case you, stuck, any }
        public var sort: Sort, count: Int, isAbove: Bool
        public init(sort: Sort, count: Int, isAbove: Bool) { self.sort = sort; self.count = count; self.isAbove = isAbove }
        /// "1 needs you above", "2 stuck below", "3 more below".
        public var words: String { "\(count) " + (sort == .you ? count == 1 ? "needs you" : "need you" : sort == .stuck ? "stuck" : "more") + (isAbove ? " above" : " below") }
    }

    /// How clearly a row shows whose middle is at `y`: 1 while its words are between the edges, less with every point they
    /// go behind one, and gone before half of them is cut. The same for its name, its state and its button.
    public static func shown(_ y: Double, half: Double = BranchRows.half, from: Double, room: Double) -> Double { 1 - min(1, max(0, (max(from - (y - half), y + half - from - room) - 3) / 9)) }

    private func isHidden(_ y: Double, _ isAbove: Bool, from: Double) -> Bool { Self.shown(y, from: from, room: room) < 0.5 && (y < from + room / 2) == isAbove }

    public func beyond(isAbove: Bool, from: Double) -> Beyond? {
        for (sort, ys) in [(Beyond.Sort.you, you), (.stuck, stuck), (.any, all)] {
            let n = ys.filter { isHidden($0, isAbove, from: from) }.count
            if n > 0 { return Beyond(sort: sort, count: n, isAbove: isAbove) }
        }
        return nil
    }

    /// Where the words lead: to the nearest of those they count, with as many of the others behind it as there is room for.
    public func way(to b: Beyond, from: Double) -> Double {
        let ys = (b.sort == .you ? you : b.sort == .stuck ? stuck : all).filter { isHidden($0, b.isAbove, from: from) }
        guard let near = b.isAbove ? ys.max() : ys.min() else { return from }
        if let half = tall[near] { return max(0, min(height - room, near - half)) }
        // Upwards it comes to the lower edge, downwards to the upper one; one that is hot to the middle.
        let wish = b.sort != .any ? near - room / 2 : b.isAbove ? near + Self.half - room : near - Self.half
        return BranchLayout.steady(wish, from: near + Self.half - room, to: min(height - room, near - Self.half), lines: all.filter { tall[$0] == nil }, room: room)
    }
}

// MARK: - The map

/// Where every line stands. Lanes are packed outward from the chat's line, the newest nearest to it, so branches rarely
/// cross; two agents share a lane when one was over, with its words, before the other began.
public struct BranchLayout: Equatable, Sendable {
    public static let live = 58.0, done = 43.0
    /// The lanes of those at work come no closer than this part of their height: below it the map scrolls. In a short window
    /// they come nearer, with the 40 points a name needs still free.
    public static let tightest = 0.78, tightestShort = 0.72

    /// What a line keeps free on the chat's side and on the far side when the lanes are at their closest. One that is over has
    /// its words along it, over the line above the chat and under it below: their lane gives way only as far as no
    /// neighbour's line or bars come to stand on them.
    static func least(isLive: Bool, isUp: Bool, tightest: Double) -> (near: Double, far: Double) {
        isLive ? (live / 2 * tightest, live / 2 * tightest) : isUp ? (19, 21) : (16, 27)
    }
    /// How far from its line the middle of a finished one's words is.
    public static func words(_ y: Double, isUp: Bool) -> Double { isUp ? y - 27 : y + 14 }

    /// The scale: from `start` at `left` to `now` at `edge`.
    public struct Scale: Equatable, Sendable {
        public var start: Double, now: Double, left: Double, edge: Double
        public init(start: Double, now: Double, left: Double, edge: Double) { self.start = start; self.now = now; self.left = left; self.edge = edge }
        /// What came after `now` stands at the edge: a chat's log can be a moment ahead of the clock its map is drawn by.
        public func x(_ t: Double) -> Double { min(edge, left + (t - start) / max(1, now - start) * (edge - left)) }
    }

    public struct Tick: Equatable, Sendable, Identifiable {
        public var parent: String, x: Double, agents: [String]
        public var id: String { "\(parent)-\(agents.first ?? "")" }
    }

    /// Each shown line's height on the map, the chat's among them.
    public var y: [String: Double] = [:]
    /// The finished ones folded into ticks, several close together as one.
    public var ticks: [Tick] = []
    /// The whole map's height: more than was given when it has to scroll.
    public var height = 0.0
    /// Where a finished one's words begin, and how wide they may be: `along` is how far they went from `home`, where they stand
    /// when nothing is in the way. `isFree`: no other agent's line goes through them.
    public struct Label: Equatable, Sendable {
        public var home: Double, along = 0.0, width: Double, isFree = true
        public var x: Double { home + along }
    }
    public var labels: [String: Label] = [:]
    /// Whose line one leaves when its own starter has none here.
    public var hang: [String: String] = [:]

    /// Which side of the chat's line each of its agents stands on: once given, an agent keeps it.
    public struct Sides: Equatable, Sendable {
        public private(set) var up: [String: Bool] = [:]
        private var weight = (up: 0, down: 0)
        public init() {}
        public mutating func give(_ run: BranchRun, at t: Double) {
            for id in run.kids(of: BranchRun.chat, at: .infinity) where up[id] == nil && run.isOn(id, at: t) {
                let isUp = weight.up <= weight.down, n = 1 + run.kids(of: id, at: .infinity).count
                up[id] = isUp
                if isUp { weight.up += n } else { weight.down += n }
            }
        }
        public static func == (a: Sides, b: Sides) -> Bool { a.up == b.up }
    }

    /// `h` and `at` with room for all, `low` at the closest: every distance between the two keeps the lines apart as well.
    struct Block { var h: Double, low: Double, from: Double, to: Double, put: [(id: String, at: Double, low: Double)] }

    /// `top` and `bottom` are kept free in `room`; `words` measures a finished agent's name with its result. `last`: where the
    /// words stood on the map before this one.
    public init(_ run: BranchRun, scale: Scale, sides: Sides, all: Bool = false, selected: String? = nil, top: Double, bottom: Double, room: Double, tightest: Double = BranchLayout.tightest, last: [String: Label] = [:], words: (BranchAgent) -> Double) {
        let t = scale.now
        let shown = Set(run.agents.keys.filter { run.isShown($0, at: t, all: all, selected: selected) })
        for id in shown where !run.isLive(id, at: t) && id != BranchRun.chat {
            guard let a = run.agents[id] else { continue }
            // As long as its own flat line when that is long: this takes no room from another.
            let width = min(max(236, scale.x(a.to ?? t) - max(scale.left, scale.x(a.from) + 44)), words(a) + 12)
            labels[id] = Label(home: max(scale.left + 4, min(scale.x(a.from) + 44, scale.edge - 24 - width)), width: width)
        }
        let names = labels
        func block(_ id: String, _ isUp: Bool) -> Block {
            let isLive = run.isLive(id, at: t), h = isLive ? Self.live : Self.done, a = run.agents[id]
            let least = Self.least(isLive: isLive, isUp: isUp, tightest: tightest), low = least.near + least.far
            let c = pack(run.kids(of: id, at: t).filter(shown.contains), isUp)
            let from = scale.x(a?.from ?? 0) - 6
            var to = Double.infinity, start = from
            if !isLive, let label = names[id] {
                to = max(scale.x(a?.to ?? t) + 44, label.x + label.width + 8)
                start = min(from, label.x - 4)
            }
            // Its helpers' lines are part of its room, however long they reach.
            for kid in c.spans { to = max(to, kid.to); start = min(start, kid.from) }
            return Block(h: h + c.h, low: low + c.low, from: start, to: to, put: [(id, h / 2, least.near)] + c.put.map { ($0.id, h + $0.at, low + $0.low) })
        }
        func pack(_ ids: [String], _ isUp: Bool) -> (h: Double, low: Double, put: [(id: String, at: Double, low: Double)], spans: [(from: Double, to: Double)]) {
            var placed: [(b: Block, at: Double, low: Double)] = []
            for b in ids.reversed().map({ block($0, isUp) }) {
                let at = ([0] + placed.map { $0.at + $0.b.h }).sorted().first { at in
                    !placed.contains { b.from < $0.b.to && $0.b.from < b.to && at < $0.at + $0.b.h && $0.at < at + b.h }
                } ?? 0
                placed.append((b, at, 0))
            }
            // The same order with the lanes at their closest: each right behind those it stands behind now.
            placed.sort { $0.at < $1.at }
            for i in placed.indices {
                let b = placed[i].b, at = placed[i].at
                placed[i].low = placed[..<i].filter { b.from < $0.b.to && $0.b.from < b.to && $0.at + $0.b.h <= at + 0.01 }.map { $0.low + $0.b.low }.max() ?? 0
            }
            return (placed.map { $0.at + $0.b.h }.max() ?? 0, placed.map { $0.low + $0.b.low }.max() ?? 0, placed.flatMap { p in p.b.put.map { ($0.id, p.at + $0.at, p.low + $0.low) } }, placed.map { ($0.b.from, $0.b.to) })
        }
        let first = run.kids(of: BranchRun.chat, at: t).filter(shown.contains)
        let up = pack(first.filter { sides.up[$0] ?? true }, true), down = pack(first.filter { !(sides.up[$0] ?? true) }, false)
        let needed = up.h + down.h + Self.live, closest = up.low + down.low + Self.live * tightest, space = max(1, room - top - bottom)
        // 1: room for all; 0: at the closest, and what has no room scrolls.
        let ease = needed <= space ? 1 : closest >= space ? 0 : (space - closest) / (needed - closest)
        func part(_ full: Double, _ low: Double) -> Double { low + (full - low) * ease }
        let taken = part(needed, closest), half = part(Self.live / 2, Self.live / 2 * tightest)
        height = max(room, taken + top + bottom)
        let main = top + (height - top - bottom - taken) / 2 + part(up.h, up.low) + half
        y[BranchRun.chat] = main
        for p in up.put { y[p.id] = main - half - part(p.at, p.low) }
        for p in down.put { y[p.id] = main + half + part(p.at, p.low) }

        fold(run, scale: scale, at: t) { !shown.contains($0) }
        clearWords(run, scale: scale, last: last)
    }

    // MARK: Words out of the way

    /// A line's own part: where it leaves its parent, runs flat, and, once over, is back.
    public struct Reach: Equatable, Sendable {
        public var from: Double, flat: Double, end: Double, back: Double
        public init(from: Double, flat: Double, end: Double, back: Double) { self.from = from; self.flat = flat; self.end = end; self.back = back }
    }

    /// `curve`: how long the line of one at work takes to its own height.
    public func reach(_ id: String, _ run: BranchRun, scale: Scale, at t: Double, curve: Double = 46) -> Reach {
        guard let a = run.agents[id] else { return .init(from: 0, flat: 0, end: 0, back: 0) }
        var from = scale.x(a.from)
        // One begun right after its starter leaves where that line is flat, not beside its curve.
        if let p = hang[id] ?? a.parent, p != BranchRun.chat { from = max(from, min(reach(p, run, scale: scale, at: t, curve: curve).flat, scale.edge - 24)) }
        if run.isLive(id, at: t) { let flat = min(from + curve, scale.edge); return .init(from: from, flat: flat, end: scale.edge, back: scale.edge) }
        let back = min(max(scale.x(a.to ?? t), from + 30) + 36, scale.edge - 22), end = max(back - 36, from + (back - from) * 0.5)
        return .init(from: from, flat: min(from + 46, end), end: end, back: back)
    }

    /// Where the curve between two heights goes through the heights of `band`: nil when it does not.
    static func crossing(_ band: ClosedRange<Double>, from a: (x: Double, y: Double), to b: (x: Double, y: Double)) -> ClosedRange<Double>? {
        guard max(a.y, b.y) >= band.lowerBound, min(a.y, b.y) <= band.upperBound else { return nil }
        guard abs(b.y - a.y) > 0.5 else { return min(a.x, b.x)...max(a.x, b.x) }
        func x(_ y: Double) -> Double {
            // Its height eases in and out as 3s² - 2s³; this is the way back from a height to s, and from there to the place.
            let v = min(1, max(0, (y - a.y) / (b.y - a.y))), s = 0.5 - sin(asin(1 - 2 * v) / 3), r = 1 - s, m = (a.x + b.x) / 2
            return a.x * r * r * r + 3 * m * s * r * r + 3 * m * s * s * r + b.x * s * s * s
        }
        let p = x(band.lowerBound), q = x(band.upperBound)
        return min(p, q)...max(p, q)
    }

    /// How high the bars over a line reach.
    static func bars(isLive: Bool) -> Double { isLive ? 24.5 : 19.25 }

    /// What goes through the place of a finished one's words, from side to side: other lines on their way out and back, lines
    /// with their bars, other words, and the marks on a line. Each with the room around it that keeps the words apart from it.
    func across(_ id: String, _ run: BranchRun, scale: Scale, reach: [String: Reach]) -> [ClosedRange<Double>] {
        guard let own = y[id] else { return [] }
        let t = scale.now, isUp = own < (y[BranchRun.chat] ?? own), middle = Self.words(own, isUp: isUp), band = (middle - 11)...(middle + 11)
        var out: [ClosedRange<Double>] = []
        func line(_ r: ClosedRange<Double>?) { if let r { out.append((r.lowerBound - 7)...(r.upperBound + 7)) } }
        func mark(_ x: Double, _ y: Double, _ r: Double) { if abs(y - middle) < 8 + r { out.append((x - r - 4)...(x + r + 4)) } }
        for (other, there) in y where other != BranchRun.chat {
            guard let r = reach[other], let a = run.agents[other], let parent = y[hang[other] ?? a.parent ?? BranchRun.chat] else { continue }
            if other != id {
                line(Self.crossing(band, from: (r.from, parent), to: (r.flat, there)))
                if middle + 9 > there - Self.bars(isLive: run.isLive(other, at: t)) + 1, middle - 9 < there + 2 { line(r.flat...max(r.flat, r.end)) }
                // Two that share a lane: each has its own part of it.
                if abs(there - own) < 12 { line(r.from...max(r.from, r.back)) }
                if let words = labels[other], abs(Self.words(there, isUp: there < (y[BranchRun.chat] ?? there)) - middle) < 18 { line(words.x...(words.x + words.width)) }
                if !run.isLive(other, at: t) { line(Self.crossing(band, from: (r.end, there), to: (r.back, parent))) }
            }
            if !run.isLive(other, at: t) { mark(r.back + 2, parent, 10.5) }
        }
        for tick in ticks { if let there = y[tick.parent] { mark(tick.x, there, tick.agents.count == 1 ? 7.5 : 9.5) } }
        for (other, there) in y {
            let end = other == BranchRun.chat || run.isLive(other, at: t) ? scale.edge : reach[other]?.end ?? scale.edge
            for ask in run.answered(other, at: t) { mark(min(end, scale.x(ask.to ?? t)), there, 8.5) }
        }
        return out
    }

    /// The least a name is cut to so that no line goes through it; where there is less room, the words stay over the line.
    public static let leastWords = 52.0

    /// Words that another agent's line goes through move along their own line to where nothing does: all of them in the nearest
    /// place with room, else as much as the widest one holds, and where none holds a word they stay. They always stand over a part of their own line, so that nobody
    /// takes them for another's. Those in `last` stand where they stood for as long as nothing goes through them there, and only
    /// then do new ones look for a place. Laid out again with its own result as `last`, nothing moves.
    private mutating func clearWords(_ run: BranchRun, scale: Scale, last: [String: Label]) {
        let reach = Dictionary(uniqueKeysWithValues: y.keys.map { ($0, self.reach($0, run, scale: scale, at: scale.now)) }), whole = labels
        /// How far along its line one's words may go. They begin before the line ends, and end after it runs flat.
        func bounds(_ id: String) -> (low: Double, high: Double, first: Double, last: Double)? {
            guard let all = whole[id], let r = reach[id] else { return nil }
            return (min(all.home, scale.left + 4), max(all.home + all.width, min(r.end, scale.edge - 24)), min(all.home + all.width, r.flat + 6), max(all.home, r.end - 6))
        }
        func put(_ id: String, _ x: Double, _ width: Double, isFree: Bool) {
            guard let old = labels[id] else { return }
            // The same place, but for what is lost in the sums.
            if old.isFree == isFree, abs(old.x - x) < 0.01, abs(old.width - width) < 0.01 { return }
            labels[id] = Label(home: old.home, along: abs(old.x - x) < 0.01 ? old.along : x - old.home, width: width, isFree: isFree)
        }
        func settle(_ id: String) {
            guard let now = labels[id], let all = whole[id], let b = bounds(id) else { return }
            let taken = across(id, run, scale: scale, reach: reach).sorted { $0.lowerBound < $1.lowerBound }
            let isHit = taken.contains { $0.lowerBound < now.x + now.width - 0.01 && $0.upperBound > now.x + 0.01 }
            if !isHit, now.isFree, now.width >= all.width - 0.01 { return }
            var free: [(from: Double, to: Double)] = [], from = b.low
            for t in taken { if t.lowerBound > from { free.append((from, min(b.high, t.lowerBound))) }; from = max(from, t.upperBound) }
            if from < b.high { free.append((from, b.high)) }
            func spot(_ f: (from: Double, to: Double)) -> (x: Double, width: Double, isHere: Bool) {
                let width = min(all.width, f.to - f.from)
                return (min(max(now.x, f.from, b.first - width), f.to - width, b.last), width, f.from < now.x + now.width && f.to > now.x)
            }
            let spots = free.filter { $0.to > $0.from && $0.from <= b.last && $0.to >= b.first }.map(spot)
            // Cut, or crossed until now, but nothing is in the way any more: they stay, and take the room that came free behind them.
            if !isHit, let here = free.first(where: { $0.from <= now.x + 0.01 && $0.to >= now.x + now.width - 0.01 }) { return put(id, now.x, min(all.width, here.to - now.x), isFree: true) }
            let holding = spots.filter { $0.width >= all.width - 0.01 }
            // Where they are cut either way, where they stand counts for half as much again: two places that take turns as the
            // wider one do not send them to and fro.
            func worth(_ s: (x: Double, width: Double, isHere: Bool)) -> Double { s.width * (s.isHere ? 1.5 : 1) }
            let best = holding.min { abs($0.x - now.x) < abs($1.x - now.x) } ?? spots.filter { $0.width >= Self.leastWords }.max { worth($0) < worth($1) }
            if let best { put(id, best.x, best.width, isFree: true) } else { put(id, now.x, min(all.width, b.high - now.x), isFree: false) }
        }
        let new = whole.filter { last[$0.key] == nil }
        for id in new.keys { labels[id] = nil }
        for (id, all) in labels {
            guard let old = last[id], let b = bounds(id) else { continue }
            let width = min(old.width, all.width)
            labels[id]?.along = old.along; labels[id]?.width = width; labels[id]?.isFree = old.isFree
            put(id, min(max(all.home + old.along, b.low, b.first - width), b.high - width, b.last), width, isFree: old.isFree)
        }
        func inOrder(_ of: [String: Label]) -> [String] { of.sorted { ($0.value.x, $0.key) < ($1.value.x, $1.key) }.map(\.key) }
        for id in inOrder(labels) { settle(id) }
        labels.merge(new) { old, _ in old }
        for id in inOrder(new) { settle(id) }
        // One that moved may have left room for those that are cut or have none: until nothing moves any more.
        for _ in 0..<12 {
            let before = labels
            for id in inOrder(before) { settle(id) }
            if labels == before { break }
        }
    }

    /// The finished ones among `isFolded`, on the line of whoever started them.
    private mutating func fold(_ run: BranchRun, scale: Scale, at t: Double, _ isFolded: (String) -> Bool) {
        var spots: [String: [(x: Double, id: String)]] = [:]
        for id in run.on(at: t) where isFolded(id) {
            guard let a = run.agents[id], let parent = a.parent, y[parent] != nil, let to = a.to else { continue }
            let x = scale.x(to)
            if x >= scale.left { spots[parent, default: []].append((x, id)) }
        }
        for (parent, all) in spots.sorted(by: { $0.key < $1.key }) {
            for spot in all.sorted(by: { ($0.x, $0.id) < ($1.x, $1.id) }) {
                if let last = ticks.last, last.parent == parent, spot.x - last.x < 15 { ticks[ticks.count - 1].agents.append(spot.id) }
                else { ticks.append(Tick(parent: parent, x: spot.x, agents: [spot.id])) }
            }
        }
    }

    /// Where a map taller than its room opens: whoever needs you in view, then who looks stuck, then the chat's line, the
    /// nearest to that line first; each with its button, as many as fit together. `lines`: all with words at the edge, none
    /// of which is cut when it can be helped.
    public static func opening(main: Double, asking: [Double], stuck: [Double] = [], lines: [Double] = [], height: Double, room: Double) -> Double {
        let half = BranchRows.half
        var low = Double.infinity, high = -Double.infinity
        func near(_ ys: [Double]) -> [Double] { ys.sorted { abs($0 - main) < abs($1 - main) } }
        for y in near(asking) + near(stuck) + [main] where max(high, y + half) - min(low, y - half) <= room { low = min(low, y - half); high = max(high, y + half) }
        guard low <= high else { return steady(main - room / 2, from: 0, to: height - room, lines: lines, room: room) }
        return steady((low + high) / 2 - room / 2, from: max(0, high - room), to: min(height - room, low), lines: lines, room: room)
    }

    /// The place nearest to `wish` between `from` and `to` where the fewest rows are cut by an edge; one still half to be
    /// seen is worse than one that is gone already.
    static func steady(_ wish: Double, from: Double, to: Double, lines: [Double], room: Double) -> Double {
        let half = BranchRows.half, from = max(0, from), to = max(from, to), wish = min(to, max(from, wish))
        // Right before and right behind each row, at either edge.
        // Typed and step by step: in one expression it is more than GitHub's compiler can work out.
        var beside: [Double] = []
        for y in lines { for at: Double in [y - half, y + half, y + half - room, y - half - room] where at > from && at < to { beside.append(at) } }
        func cut(_ at: Double) -> Int {
            lines.reduce(0) { sum, y in
                let gone = max(at - (y - half), y + half - at - room), isWhole = gone <= 3 || gone >= half * 2 - 3
                return sum + (isWhole ? 0 : BranchRows.shown(y, from: at, room: room) > 0 ? 3 : 1)
            }
        }
        var best = wish, fewest = cut(wish)
        for at: Double in [from, to] + beside {
            let n = cut(at)
            if n < fewest || (n == fewest && abs(at - wish) < abs(best - wish)) { best = at; fewest = n }
        }
        return best
    }

    /// Where to go so that one of these lines is in view: nil when one is, else the nearest is brought to the middle.
    public static func bringing(_ lines: [Double], height: Double, room: Double, from: Double) -> Double? {
        guard !lines.isEmpty, !lines.contains(where: { $0 - 20 >= from && $0 + 20 <= from + room }), let y = lines.min(by: { abs($0 - from - room / 2) < abs($1 - from - room / 2) }) else { return nil }
        return min(max(0, height - room), max(0, y - room / 2))
    }

    /// The bars that fit on a line `width` points apart: in each place the sort seen most there, the newest on a tie.
    /// The places are stretches of the clock whose length only doubles: past bars keep their colour while the line grows.
    public static func bars(_ steps: ArraySlice<AgentStep>, scale: Scale, from: Double, width: Double = 4) -> [(x: Double, sort: AgentStepSort)] {
        var out: [(x: Double, sort: AgentStepSort)] = [], slot = Int.min, tally = [0, 0, 0], at = 0.0, last = AgentStepSort.read
        let sorts: [AgentStepSort] = [.read, .edit, .run]
        let least = width * max(1, scale.now - scale.start) / max(1, scale.edge - scale.left), stretch = pow(2, log2(least).rounded(.up))
        func flush() {
            guard slot != .min, let most = tally.max() else { return }
            let sort = sorts.firstIndex(of: last).map { tally[$0] == most } == true ? last : sorts[tally.firstIndex(of: most) ?? 0]
            out.append((max(at, (out.last?.x ?? -.infinity) + width), sort))
        }
        for step in steps where step.sort != .other {
            let x = scale.x(step.at)
            guard x >= from else { continue }
            let next = Int((step.at / stretch).rounded(.down))
            if next != slot { flush(); slot = next; tally = [0, 0, 0]; at = x }
            if let i = sorts.firstIndex(of: step.sort) { tally[i] += 1 }
            last = step.sort
        }
        flush()
        return out
    }

    /// Minutes between the grid's lines, so its clock times stand apart.
    public static func gridStep(_ scale: Scale, apart: Double = 86) -> Double {
        let perMinute = (scale.edge - scale.left) / max(1, (scale.now - scale.start) / 60)
        return [1, 2, 5, 10, 15, 20, 30, 60, 120, 180, 240].first { $0 * perMinute >= apart } ?? 480
    }
}

// MARK: - Several chats

/// One chat among others: what its lane counts, how urgent it is, and what it says first.
extension BranchRun {
    /// The chat itself counts only when it asks you, looks stuck, or works without agents.
    public func laneCounts(at t: Double) -> [BranchState.Kind: Int] {
        var out = counts(at: t)
        let kind = state(of: Self.chat, at: t).kind
        if kind == .you || kind == .stuck || kind == .working && !kids(of: Self.chat, at: t).contains(where: { isLive($0, at: t) }) { out[kind, default: 0] += 1 }
        return out
    }

    /// Who asks you, the one that waits longest first; then who looks stuck, the one that is quiet longest first.
    public func urgent(at t: Double) -> [(id: String, state: BranchState, since: Double)] {
        ([Self.chat] + on(at: t)).compactMap { id -> (id: String, state: BranchState, since: Double)? in
            let s = state(of: id, at: t)
            switch s.kind {
            case .you: return (id, s, agents[id]?.asks.last { $0.isOpen(at: t) }?.from ?? t)
            case .stuck: return (id, s, lastSign(of: id, at: t))
            default: return nil
            }
        }.sorted { ($0.state.kind == .you ? 0 : 1, $0.since, $0.id) < ($1.state.kind == .you ? 0 : 1, $1.since, $1.id) }
    }

    /// Needs you, looks stuck, at work, finished; and the time that decides between two of a kind: the older first, of
    /// those finished the newer.
    public func laneRank(at t: Double) -> (kind: Int, at: Double) {
        if let first = urgent(at: t).first { return (first.state.kind == .you ? 0 : 1, first.since) }
        if isGoing(at: t) { return (2, agents[Self.chat]?.from ?? start) }
        return (3, -(agents.values.compactMap(\.to).filter { $0 <= t }.max() ?? 0))
    }
    public func isGoing(at t: Double) -> Bool { agents.values.contains { isLive($0.id, at: t) } }

    /// For a folded lane: the chat's line with everyone's steps on it, and no waits.
    public func folded(at t: Double) -> BranchRun {
        var out = self
        out.agents[Self.chat]?.steps = agents.keys.flatMap { steps(of: $0, at: t) }.sorted { ($0.at, $0.id) < ($1.at, $1.id) }
        for id in agents.keys { out.agents[id]?.asks = []; if id != Self.chat { out.agents[id]?.steps = [] } }
        return out
    }
}

/// How several lanes share a card: at most four are open, each at least `least` high, the others fold.
public struct BranchLanes: Equatable, Sendable {
    public static let most = 4, least = 112.0, fold = 40.0
    public var open: Int, height: Double, total: Double
    /// `finished` of them, the last ones, never take the room of those at work.
    public init(_ count: Int, finished: Int = 0, room: Double) {
        var n = min(Self.most, count > finished ? count - finished : count)
        while n > 1, (room - Double(count - n) * Self.fold) / Double(n) < Self.least { n -= 1 }
        open = n
        height = n == 0 ? 0 : max(Self.least, (room - Double(count - n) * Self.fold) / Double(n))
        total = height * Double(n) + Double(count - n) * Self.fold
    }
    public func height(_ i: Int) -> Double { i < open ? height : Self.fold }
    public func top(_ i: Int) -> Double { Double(min(i, open)) * height + Double(max(0, i - open)) * Self.fold }
}

extension BranchLayout {
    /// How far apart an open lane's lines are, and whether each has its own words beside it.
    public struct Pitch: Equatable, Sendable { public var step: Double, isWide: Bool }

    /// An open lane: a line for the chat and each agent at work, the newest nearest to the chat, each helper beyond its
    /// starter; every finished one is a tick. All of it fits, however many there are.
    public static func lane(_ run: BranchRun, scale: Scale, sides: Sides, at t: Double, top: Double, height: Double) -> (layout: BranchLayout, pitch: Pitch) {
        var l = BranchLayout(height: height)
        // Of a finished one only its helpers still at work are here, on the line before it.
        func below(_ id: String) -> [String] { run.kids(of: id, at: t).flatMap { run.isLive($0, at: t) ? [$0] : below($0) } }
        func rows(_ ids: [String], _ parent: String) -> [String] {
            ids.sorted { (run.agents[$0]?.from ?? 0, $0) > (run.agents[$1]?.from ?? 0, $1) }.flatMap { id -> [String] in
                if run.agents[id]?.parent != parent { l.hang[id] = parent }
                return [id] + rows(below(id), id)
            }
        }
        func isUp(_ id: String) -> Bool { var top = id; while let p = run.agents[top]?.parent, p != BranchRun.chat { top = p }; return sides.up[top] ?? true }
        let first = below(BranchRun.chat), up = rows(first.filter(isUp), BranchRun.chat), down = rows(first.filter { !isUp($0) }, BranchRun.chat)
        // Words beside each line, when there is room for them.
        let isWide = height > 200 && (height - 72) / Double(max(1, up.count + down.count)) >= 24
        let edges = isWide ? 26.0 : 24, middle = isWide ? 46.0 : 0, from = isWide ? 0.5 : 1
        let step = min(isWide ? 33 : 26, (height - edges - middle) / Double(max(1, up.count + down.count)))
        let main = top + (isWide ? 14 : 16) + (height - edges - Double(up.count + down.count) * step - middle) / 2 + Double(up.count) * step + middle / 2
        l.y[BranchRun.chat] = main
        for (i, id) in up.enumerated() { l.y[id] = main - middle / 2 - (Double(i) + from) * step }
        for (i, id) in down.enumerated() { l.y[id] = main + middle / 2 + (Double(i) + from) * step }
        l.fold(run, scale: scale, at: t) { !run.isLive($0, at: t) }
        return (l, .init(step: step, isWide: isWide))
    }

    /// A folded lane: one line, with a tick for each finished agent the chat started.
    public static func folded(_ run: BranchRun, scale: Scale, at t: Double, y: Double) -> BranchLayout {
        var l = BranchLayout(height: fold)
        l.y[BranchRun.chat] = y
        l.fold(run, scale: scale, at: t) { !run.isLive($0, at: t) }
        return l
    }
    private static var fold: Double { BranchLanes.fold }
    private init(height: Double) { self.height = height }
}
