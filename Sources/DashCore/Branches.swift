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
    /// Lanes come no closer than this part of their height: below it the map scrolls. In a short window they come nearer,
    /// with the 40 points a name needs still free; not while the finished ones have lines of their own, whose words need more.
    public static let tightest = 0.78, tightestShort = 0.72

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
    /// Where a finished one's words begin, and how wide they may be.
    public var labels: [String: (x: Double, width: Double)] = [:]
    /// Whose line one leaves when its own starter has none here.
    public var hang: [String: String] = [:]

    public static func == (a: BranchLayout, b: BranchLayout) -> Bool {
        a.y == b.y && a.ticks == b.ticks && a.height == b.height && a.hang == b.hang && a.labels.count == b.labels.count && a.labels.allSatisfy { b.labels[$0.key]?.x == $0.value.x && b.labels[$0.key]?.width == $0.value.width }
    }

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

    struct Block { var h: Double, from: Double, to: Double, put: [(id: String, at: Double)] }

    /// `top` and `bottom` are kept free in `room`; `words` measures a finished agent's name with its result.
    public init(_ run: BranchRun, scale: Scale, sides: Sides, all: Bool = false, selected: String? = nil, top: Double, bottom: Double, room: Double, tightest: Double = BranchLayout.tightest, words: (BranchAgent) -> Double) {
        let t = scale.now
        let shown = Set(run.agents.keys.filter { run.isShown($0, at: t, all: all, selected: selected) })
        for id in shown where !run.isLive(id, at: t) && id != BranchRun.chat {
            guard let a = run.agents[id] else { continue }
            // As long as its own flat line when that is long: this takes no room from another.
            let width = min(max(236, scale.x(a.to ?? t) - max(scale.left, scale.x(a.from) + 44)), words(a) + 12)
            labels[id] = (max(scale.left + 4, min(scale.x(a.from) + 44, scale.edge - 24 - width)), width)
        }
        let names = labels
        func block(_ id: String) -> Block {
            let isLive = run.isLive(id, at: t), h = isLive ? Self.live : Self.done, a = run.agents[id]
            let c = pack(run.kids(of: id, at: t).filter(shown.contains))
            let from = scale.x(a?.from ?? 0) - 6
            var to = Double.infinity, start = from
            if !isLive, let label = names[id] {
                to = max(scale.x(a?.to ?? t) + 44, label.x + label.width + 8)
                start = min(from, label.x - 4)
            }
            // Its helpers' lines are part of its room, however long they reach.
            for kid in c.spans { to = max(to, kid.to); start = min(start, kid.from) }
            return Block(h: h + c.h, from: start, to: to, put: [(id, h / 2)] + c.put.map { ($0.id, h + $0.at) })
        }
        func pack(_ ids: [String]) -> (h: Double, put: [(id: String, at: Double)], spans: [(from: Double, to: Double)]) {
            var placed: [(b: Block, at: Double)] = []
            for b in ids.reversed().map(block) {
                let at = ([0] + placed.map { $0.at + $0.b.h }).sorted().first { at in
                    !placed.contains { b.from < $0.b.to && $0.b.from < b.to && at < $0.at + $0.b.h && $0.at < at + b.h }
                } ?? 0
                placed.append((b, at))
            }
            return (placed.map { $0.at + $0.b.h }.max() ?? 0, placed.flatMap { p in p.b.put.map { ($0.id, p.at + $0.at) } }, placed.map { ($0.b.from, $0.b.to) })
        }
        let first = run.kids(of: BranchRun.chat, at: t).filter(shown.contains)
        let up = pack(first.filter { sides.up[$0] ?? true }), down = pack(first.filter { !(sides.up[$0] ?? true) })
        let needed = up.h + down.h + Self.live, space = max(1, room - top - bottom)
        let factor = min(1, max(tightest, space / needed))
        height = max(room, needed * factor + top + bottom)
        let main = top + (height - top - bottom - needed * factor) / 2 + (up.h + Self.live / 2) * factor
        y[BranchRun.chat] = main
        for p in up.put { y[p.id] = main - (Self.live / 2 + p.at) * factor }
        for p in down.put { y[p.id] = main + (Self.live / 2 + p.at) * factor }

        fold(run, scale: scale, at: t) { !shown.contains($0) }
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
        let beside = lines.flatMap { [$0 - half, $0 + half, $0 + half - room, $0 - half - room] }.filter { $0 > from && $0 < to }
        func cut(_ at: Double) -> Int {
            lines.reduce(0) { sum, y in
                let gone = max(at - (y - half), y + half - at - room), isWhole = gone <= 3 || gone >= half * 2 - 3
                return sum + (isWhole ? 0 : BranchRows.shown(y, from: at, room: room) > 0 ? 3 : 1)
            }
        }
        return ([wish, from, to] + beside).map { (at: $0, cut: cut($0)) }.min { ($0.cut, abs($0.at - wish)) < ($1.cut, abs($1.at - wish)) }?.at ?? wish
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
