import BoardCore
import Foundation

/// Production-only views of the EAS data, as pure functions so `--release-board-selfcheck` can run them
/// on made-up groups. The board's `updates` list merges every branch; Prod must never show or roll back
/// anything but the channel `production`'s branch.
enum ProductionUpdates {
    static let channel = "production"

    /// The branch the production channel points at (the channel map when known, else the name).
    static func branch(channels: [String: String]) -> String { channels[channel] ?? channel }

    /// Update groups of the production branch, newest first. Collapsed duplicates keep their `alsoGroups`.
    static func list(_ updates: [EASUpdateGroup], channels: [String: String]) -> [EASUpdateGroup] {
        let name = branch(channels: channels)
        return updates.filter { $0.branch == name }.sorted { $0.createdAt > $1.createdAt }
    }

    /// The update users run now: the newest production update that is not itself a rollback marker.
    static func latest(_ updates: [EASUpdateGroup], channels: [String: String]) -> EASUpdateGroup? {
        list(updates, channels: channels).first
    }

    /// The rollback Prod may offer: from the latest production update to the one before it, nothing else.
    static func rollback(_ updates: [EASUpdateGroup], channels: [String: String]) -> BoardActions.Rollback? {
        guard let from = latest(updates, channels: channels), from.alsoGroups.isEmpty,
              let previous = EASBoard.previousGroup(of: from, in: updates) else { return nil }
        return BoardActions.Rollback(channel: channel, branch: from.branch, fromGroup: from.group, toGroup: previous.group)
    }

    /// The store's rule: only the latest production update is rolled back from.
    static func canRollBack(_ group: EASUpdateGroup, updates: [EASUpdateGroup], channels: [String: String]) -> Bool {
        isLatest(group, in: updates, channels: channels) && group.branch == branch(channels: channels)
    }

    /// Whether this row is the one marked "Latest" and carrying "Roll back…".
    static func isLatest(_ group: EASUpdateGroup, in updates: [EASUpdateGroup], channels: [String: String]) -> Bool {
        latest(updates, channels: channels)?.group == group.group
    }
}

/// The deploy verdict as one short word the rows and the "Healthy" check can compare.
enum DeployVerdictText {
    static func word(_ verdict: DeployVerdict?, note: String?) -> String {
        guard let verdict else { return note ?? "" }
        switch verdict.state {
        case .same, .better: return "Healthy"
        case .worse: return "Worse"
        case .collecting: return "Checking"
        case .noPrevious: return "No baseline"
        }
    }
}

/// The dev cluster as read, never as guessed from the clock. `reachable` is the board's probe: true it
/// answered, false it did not, nil it was not asked yet or the probe has no URL.
struct DevClusterReading: Equatable {
    enum Word: Equatable { case on, off, unknown }
    var word: Word
    var detail: String

    static func read(config: DevClusterConfig, reachable: Bool?, at date: Date) -> DevClusterReading {
        guard config.enabled else { return .init(word: .unknown, detail: "Hidden in builds.json") }
        let schedule = DevClusterSchedule.state(config, at: date)
        switch reachable {
        case true?:
            return .init(word: .on, detail: "answers · off at \(config.offFrom)")
        case false?:
            return schedule.isOn
                ? .init(word: .off, detail: "no answer (schedule says on)")
                : .init(word: .off, detail: "night shutdown · \(DevClusterSchedule.left(schedule.minutesLeft))")
        case nil:
            // The probe needs `devCluster.url`; without one nothing is ever asked, so say that rather than "not checked yet".
            return .init(word: .unknown, detail: config.url == nil
                ? "no address to check · schedule says \(schedule.isOn ? "on" : "off") · set devCluster.url"
                : "checking · schedule says \(schedule.isOn ? "on" : "off")")
        }
    }
}
