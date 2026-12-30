import Foundation

/// When a health check is worth a notification. A figure that sits at its limit goes over and back many times an
/// hour: it is told once, and again only after the check was fine for 15 minutes in a row, or when it goes from
/// Watch to Act now. Kept over a restart of the app, so opening it again tells nothing twice.
public struct CheckAlerts: Codable, Equatable, Sendable {
    /// What one check was last told as, and since when it has been fine again.
    struct Told: Codable, Equatable, Sendable {
        /// The worst it has been since it was told.
        var hue: LHue
        /// False when the owner was at the Mac: it counts as seen while it lasts, but nothing was sent.
        var posted: Bool
        var fineSince: Double?
    }

    /// How long a check must be fine before it can be told again.
    public static let fineFor: Double = 15 * 60

    var told: [String: Told] = [:]

    public init() {}

    /// One reading of a check, at `now`. True when it is to be told; `canPost` is whether a notification may be sent
    /// now (the screen is locked). A check that was not measured is neither fine nor told.
    public mutating func take(_ id: String, _ hue: LHue, now: Double, canPost: Bool) -> Bool {
        guard hue == .bad || hue == .warn else {
            guard var last = told[id] else { return false }
            if hue == .ok {
                let since = last.fineSince ?? now
                last.fineSince = since
                // Nothing was sent for it, so there is nothing to hold back.
                if !last.posted || now - since >= Self.fineFor { told[id] = nil } else { told[id] = last }
            } else if last.fineSince != nil {
                last.fineSince = nil
                told[id] = last
            }
            return false
        }
        if var last = told[id], last.hue <= hue {
            if last.fineSince != nil { last.fineSince = nil; told[id] = last }
            return false
        }
        told[id] = Told(hue: hue, posted: canPost || told[id]?.posted == true, fineSince: nil)
        return canPost
    }
}
