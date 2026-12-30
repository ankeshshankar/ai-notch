import BoardCore
import Foundation
import NotchCore

/// What the dashboard's sidebar and pages are drawn again for at once: who works or waits, the runs, the pull
/// requests, the issues and production's state. Anything else shows with the next five-second tick. Plain values
/// from the notch's own stores: nothing is read or put into words for it.
struct BoardSnapshot: Equatable {
    struct Agent: Equatable {
        var id: String
        var phase: Phase
        var since: Double
        /// Its agents at work.
        var helpers: [String]
    }

    var agents: [Agent] = []
    var runs: [BuildRow] = []
    var pullRequests: [PullRequest] = []
    var issues: [LinearIssue] = []
    var production: ProdStore.Level = .unknown
    var productionAlerts = 0
}

@MainActor
enum BoardAssembler {
    static func live(sessions: SessionStore, builds: BuildStore, reviews: ReviewStore, prod: ProdStore, board: ReleaseBoardStore, now: Double) -> BoardSnapshot {
        BoardSnapshot(
            agents: sessions.listed.map { s in
                .init(id: s.id, phase: s.phase, since: s.waitingSince ?? s.turnStartedAt ?? s.startedAt, helpers: s.runningAgents.map(\.id))
            },
            runs: builds.rowsAnyScope, pullRequests: reviews.mine + reviews.toReview, issues: board.linear,
            production: prod.level, productionAlerts: prod.askingCount)
    }
}
