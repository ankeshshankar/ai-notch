import Foundation
import NotchCore

/// The first time in each chat's transcript, read once per chat (a chat's first line never changes).
@MainActor enum ChatStarts {
    private static var known: [String: Double] = [:]
    private static var tried: [String: Date] = [:]

    static func of(_ sessions: [SessionState]) -> [String: Double] {
        var out: [String: Double] = [:]
        for s in sessions {
            guard let path = s.transcriptPath else { continue }
            if let at = known[path] { out[s.id] = at; continue }
            // A transcript with no timed line yet is asked again after a minute.
            if let last = tried[path], Date().timeIntervalSince(last) < 60 { continue }
            tried[path] = Date()
            if let at = ChatStart.read(path) { known[path] = at; out[s.id] = at }
        }
        return out
    }
}
