import Combine
import Foundation
import NotchCore

extension SessionStore {
    /// A change of the session list, at most every 2 s: what the dashboard's pages redraw on (subagents, titles, phases).
    var dashChanges: AnyPublisher<Void, Never> {
        $sessions.dropFirst().removeDuplicates().map { _ in () }
            .throttle(for: .seconds(2), scheduler: RunLoop.main, latest: true).eraseToAnyPublisher()
    }
}
