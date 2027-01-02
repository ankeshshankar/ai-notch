import Foundation

/// The automatic runs of a day, each with the chat of yours it counts for. One count for Today and for Agents, so the
/// number on the street and the row that it opens agree.
public struct AutomaticRuns: Equatable, Sendable {
    /// By your own chat's id: the runs it started, itself or through another run. Those going on now first, then the newest.
    public private(set) var under: [String: [String]] = [:]
    /// The runs that no chat of yours is known to have started.
    public private(set) var others: [String] = []

    public init() {}

    /// `parents`: who started whom, also through a run that is not counted here.
    public init(_ runs: [String], parents: [String: String], own: Set<String>) {
        for run in runs {
            var next = parents[run], seen: Set<String> = [run]
            // Up through the runs in between, to the first chat of yours. A circle ends nowhere.
            while let id = next, !own.contains(id) { next = seen.insert(id).inserted ? parents[id] : nil }
            if let chat = next { under[chat, default: []].append(run) } else { others.append(run) }
        }
    }

    /// `day`: every lane since midnight. `folded`: the live runs kept out of your own chats. `shown`: the live chats that
    /// stand for themselves, with a run that asks you for something among them: it is not counted while it does.
    public init(day: [DayLane], folded: [SessionState], shown: [SessionState]) {
        let here = Set(folded.map(\.id)), standing = Set(shown.map(\.id))
        let stored = day.filter { $0.isAutomatic && !here.contains($0.id) && !standing.contains($0.id) }
            .sorted { ($0.requests.last?.start ?? 0, $0.id) > ($1.requests.last?.start ?? 0, $1.id) }
        var parents = [String: String]()
        for lane in day where lane.isAutomatic { parents[lane.id] = lane.parent }
        for state in folded + shown where state.isAutomatic { if let parent = state.parentId { parents[state.id] = parent } }
        let own = Set(day.lazy.filter { !$0.isAutomatic && !here.contains($0.id) }.map(\.id)).union(shown.lazy.filter { !$0.isAutomatic }.map(\.id))
            .subtracting(shown.lazy.filter(\.isAutomatic).map(\.id))
        self.init(folded.map(\.id) + stored.map(\.id), parents: parents, own: own)
    }

    public var count: Int { others.count + under.values.reduce(0) { $0 + $1.count } }

    /// "28 automatic runs".
    public static func words(_ n: Int) -> String { n == 1 ? "1 automatic run" : "\(n) automatic runs" }
}
