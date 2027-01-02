import Foundation

// The day's history of every chat, as the notch lanes and the dashboard timeline draw it.
// Times are seconds since 1970, like SessionState. An open end (`nil`) means "still going". An end without an outcome
// means it is over and nothing told how: you wrote again while it still worked.

/// How a request or a step ended.
public enum DayOutcome: String, Codable, Sendable {
    case finished, failed, stopped
}

/// One step of a request: a tool call, or several of the same kind joined together.
public struct DayStep: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    /// A short plain phrase ("Running tests"). Nil when nothing plain is known: draw no text, never a cut one.
    public var phrase: String?
    public var start: Double
    public var end: Double?
    public var outcome: DayOutcome?

    public init(id: String, phrase: String?, start: Double, end: Double? = nil, outcome: DayOutcome? = nil) {
        self.id = id; self.phrase = phrase; self.start = start; self.end = end; self.outcome = outcome
    }
}

/// A time the chat stood still for an answer from the user.
public struct DayWait: Codable, Sendable, Equatable {
    public var start: Double
    public var end: Double?
    public var reason: String?

    public init(start: Double, end: Double? = nil, reason: String? = nil) {
        self.start = start; self.end = end; self.reason = reason
    }
}

/// One request the user made, with what the agent did for it.
public struct DayRequest: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    /// Two to four words ("Search box").
    public var title: String
    public var start: Double
    public var end: Double?
    public var outcome: DayOutcome?
    /// In order. One that runs agents in the background may end after the request does, when you asked for more meanwhile.
    public var steps: [DayStep]
    public var waits: [DayWait]

    public init(id: String, title: String, start: Double, end: Double? = nil, outcome: DayOutcome? = nil,
                steps: [DayStep] = [], waits: [DayWait] = []) {
        self.id = id; self.title = title; self.start = start; self.end = end; self.outcome = outcome
        self.steps = steps; self.waits = waits
    }
}

/// One chat's day.
public struct DayLane: Codable, Sendable, Equatable, Identifiable {
    /// The session id, the same as `SessionState.id`.
    public var id: String
    public var title: String
    public var repository: String?
    /// False when waits before the app began recording them are missing, so a view can say so.
    public var waitsAreComplete: Bool
    /// Oldest first.
    public var requests: [DayRequest]
    /// Another chat or a script started it, not you; which chat, when that is known.
    public var isAutomatic: Bool
    public var parent: String?

    public init(id: String, title: String, repository: String? = nil, waitsAreComplete: Bool = true,
                requests: [DayRequest], isAutomatic: Bool = false, parent: String? = nil) {
        self.id = id; self.title = title; self.repository = repository
        self.waitsAreComplete = waitsAreComplete; self.requests = requests
        self.isAutomatic = isAutomatic; self.parent = parent
    }
}

/// Where the views read the day from: the real store, or a fixture.
public protocol DayHistoryReading: Sendable {
    /// Lanes with a request between the two times. Requests outside them are left out; one that reaches over an edge keeps
    /// its true start and end.
    func lanes(from: Double, to: Double) -> [DayLane]
}
