import NotchCore
import SwiftUI

/// How Production reads in words and colour, on its panel.
enum ProdWords {
    /// "2 alerting · 1 incident", "1 warning": nil when nothing needs a look.
    static func words(level: ProdStore.Level, snapshot: ProdSnapshot) -> String? {
        switch level {
        case .alert:
            let parts = [snapshot.alertCount > 0 ? "\(snapshot.alertCount) alerting" : nil,
                         snapshot.incidents.isEmpty ? nil : snapshot.incidents.count == 1 ? "1 incident" : "\(snapshot.incidents.count) incidents"]
            return parts.compactMap { $0 }.joined(separator: " · ")
        case .warn:
            return snapshot.warnCount > 0 ? "\(snapshot.warnCount) warning" : nil
        default: return nil
        }
    }

    static func color(_ level: ProdStore.Level) -> Color {
        switch level {
        case .unknown: return Palette.ink3
        case .ok: return Palette.done
        case .warn: return Palette.waiting
        case .alert: return Palette.failed
        }
    }
}
