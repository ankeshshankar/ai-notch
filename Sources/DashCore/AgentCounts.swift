import Foundation
import NotchCore

public enum AgentCounts {
    /// The chat's name: its title, else the start of the first prompt; empty when it has neither.
    public static func title(of s: SessionState) -> String {
        if let t = s.sessionTitle, !t.isEmpty { return t }
        if let p = s.firstPrompt?.trimmingCharacters(in: .whitespacesAndNewlines), !p.isEmpty {
            return String(p.prefix(60))
        }
        return ""
    }
}
