import Foundation

/// An agent that stands still: it waits for your answer, or it went quiet with nothing running.
public struct AgentStop: Equatable, Sendable, Identifiable {
    public enum Kind: String, Equatable, Sendable { case waits, stuck }
    public var kind: Kind
    public var session: String
    /// The helper; nil for the chat itself.
    public var agent: String?
    /// The helper's or the chat's name.
    public var name: String
    /// The chat it works for.
    public var chat: String
    /// When it began to wait, or its last sign of life.
    public var since: Double
    /// What it asks you.
    public var question: String?

    public init(kind: Kind, session: String, agent: String? = nil, name: String, chat: String, since: Double, question: String? = nil) {
        self.kind = kind; self.session = session; self.agent = agent; self.name = name; self.chat = chat; self.since = since; self.question = question
    }

    /// Who stands still, whenever it does.
    public var who: String { "\(kind.rawValue):\(session)/\(agent ?? BranchRun.chat)" }
    /// Names this stop: one that moves and stops again is another.
    public var id: String { "\(who)@\(Int(since))" }
}

/// Decides when to tell that agents stand still: once for each stop, and once for all that stop within a minute.
/// Pure: the stops and the time come in, at most one alert comes out.
public struct AgentWatch: Equatable, Sendable {
    /// Agents that stop this close together are told in one line.
    public static let together: Double = 60
    /// What was told of a stop that is over is forgotten after this long.
    static let keepFor: Double = 86_400
    /// The last sign of the same stop, read again after a restart, can lie a moment earlier.
    static let slack: Double = 1

    /// By who: the start of the last stop that was told, and of the last one put off with "Not now".
    public private(set) var told: [String: Double]
    public private(set) var muted: [String: Double]
    /// When the first stop of the group that is waited for reached its time.
    private var holding: Double?

    public init(told: [String: Double] = [:], muted: [String: Double] = [:]) { self.told = told; self.muted = muted }

    private static func holds(_ marks: [String: Double], _ stop: AgentStop) -> Bool { marks[stop.who].map { $0 >= stop.since - slack } ?? false }
    public func wasTold(_ stop: AgentStop) -> Bool { Self.holds(told, stop) }
    public func isMuted(_ stop: AgentStop) -> Bool { Self.holds(muted, stop) }

    /// `stops`: those that stand still for the chosen time already. `next`: when others will, if they do not move.
    /// Gives the ones to tell now, those that ask you first; empty for none.
    public mutating func step(_ stops: [AgentStop], next: [Double] = [], now: Double) -> [AgentStop] {
        let here = Set(stops.map(\.who))
        told = told.filter { here.contains($0.key) || now - $0.value < Self.keepFor }
        muted = muted.filter { here.contains($0.key) || now - $0.value < Self.keepFor }
        let fresh = stops.filter { !wasTold($0) }
        guard !fresh.isEmpty else { holding = nil; return [] }
        let began = holding ?? now
        holding = began
        // Another is about to stand still too: one line for both, a minute later at most.
        if now < began + Self.together, next.contains(where: { $0 > now && $0 <= began + Self.together }) { return [] }
        holding = nil
        for stop in fresh { told[stop.who] = stop.since }
        return Self.order(fresh)
    }

    public mutating func mute(_ stops: [AgentStop]) { for stop in stops { muted[stop.who] = stop.since } }

    /// A question before a stuck agent, the longest first.
    public static func order(_ stops: [AgentStop]) -> [AgentStop] {
        stops.sorted { ($0.kind == .waits ? 0 : 1, $0.since, $0.who) < ($1.kind == .waits ? 0 : 1, $1.since, $1.who) }
    }
}

/// The words for agents that stand still, the same in the notch, on Today and in a notification.
public enum StopWords {
    /// "Phone checker looks stuck", "3 agents look stuck".
    public static func stuck(_ stops: [AgentStop]) -> String { stops.count == 1 ? "\(stops[0].name) looks stuck" : "\(stops.count) agents look stuck" }

    /// "No step for 12 min, and nothing is running.", "Phone checker, Price checker and Parcel search."
    public static func stuckLine(_ stops: [AgentStop], now: Double) -> String {
        stops.count == 1 ? "No step for \(BranchRun.length(now - stops[0].since)), and nothing is running." : names(stops.map(\.name)) + "."
    }

    /// The question itself; else who waits.
    public static func asks(_ stop: AgentStop) -> String { stop.question ?? "\(stop.name) waits for you" }
    public static func asksLine(_ stop: AgentStop, now: Double) -> String { "\(stop.name) has waited \(BranchRun.length(now - stop.since)) for your answer." }

    /// What a notification says of them. A question stands first; stuck ones told with it follow in the text.
    public static func notice(_ stops: [AgentStop], now: Double) -> (title: String, body: String, asks: Bool)? {
        let asking = stops.filter { $0.kind == .waits }, still = stops.filter { $0.kind == .stuck }
        guard let first = asking.first else { return still.isEmpty ? nil : (stuck(still), stuckLine(still, now: now), false) }
        let rest = [asking.count > 1 ? "\(names(asking.dropFirst().map(\.name))) \(asking.count > 2 ? "wait" : "waits") for you too." : nil, still.isEmpty ? nil : stuck(still) + "."].compactMap { $0 }
        return ("\(first.name) \(first.question == nil ? "waits for you" : "has a question")", ([first.question ?? asksLine(first, now: now)] + rest).joined(separator: " "), true)
    }

    /// "A, B and C"; from five on "A, B, C and 2 more".
    public static func names(_ all: [String]) -> String {
        guard all.count > 1 else { return all.first ?? "" }
        if all.count > 4 { return all.prefix(3).joined(separator: ", ") + " and \(all.count - 3) more" }
        return all.dropLast().joined(separator: ", ") + " and " + all[all.count - 1]
    }
}

extension BranchRun {
    /// Since when an agent has been quiet with nothing running that would explain it: at work, not waiting for you, no command in
    /// or behind it, no helper of its own at work. Nil when it is not so. How long is too long is for the caller to say.
    public func quietSince(_ id: String, at t: Double) -> Double? {
        guard isLive(id, at: t), let agent = agents[id], !agent.asks.contains(where: { $0.from <= t && ($0.to ?? .infinity) > t }), running(id, at: t) == nil,
              !kids(of: id, at: t).contains(where: { isLive($0, at: t) }) else { return nil }
        return lastSign(of: id, at: t)
    }
}
