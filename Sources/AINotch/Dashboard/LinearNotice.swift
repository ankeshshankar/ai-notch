import BoardCore
import SwiftUI

/// What a page says when the list on screen is not a fresh one. Nil while all is well.
struct LinearNotice: Equatable {
    var title: String
    var detail: String
    var symbol = "exclamationmark.triangle.fill"
    /// Signing in again is the cure, so the button is the main one.
    var reconnect = false

    static func of(_ state: BoardSource, readAt: Double) -> LinearNotice? {
        let last = readAt > 0 ? "Showing the list from \(when(readAt))." : "No list has been read yet."
        switch state {
        case .idle, .loading, .ok: return nil
        case .needsKey: return LinearNotice(title: "Linear is not connected", detail: last, symbol: "person.crop.circle.badge.questionmark", reconnect: true)
        case .signInEnded: return LinearNotice(title: "Your Linear sign-in ended", detail: last, symbol: "person.crop.circle.badge.exclamationmark", reconnect: true)
        case .outdated: return LinearNotice(title: "Linear changed. Update AI Notch.", detail: "Reconnecting does not help. " + last)
        case .failed(let why): return LinearNotice(title: "Linear did not answer (\(why))", detail: last)
        }
    }

    /// "2:02 PM" today, "2:02 PM, 22 Dec" before.
    static func when(_ t: Double) -> String {
        DKSource.clock(t)
    }
}
