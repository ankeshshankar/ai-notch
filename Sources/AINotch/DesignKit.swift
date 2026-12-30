import AppKit
import SwiftUI

// What the review and the notch still share with the dashboard. The dashboard's own look is Dashboard/Kit.

/// The one status vocabulary. Colour is only the second signal: the symbol and the word carry it.
enum DashStatus: Equatable, Sendable {
    case ok, warn, bad, idle, run

    var symbol: String {
        switch self {
        case .ok: "checkmark.circle.fill"
        case .warn: "exclamationmark.triangle.fill"
        case .bad: "xmark.octagon.fill"
        case .idle: "clock"
        case .run: "circle.dotted"
        }
    }

    var color: Color {
        switch self {
        case .ok: .green
        case .warn: .yellow
        case .bad: .red
        case .idle, .run: .secondary
        }
    }

    /// The default word, for a place that has nothing more specific to say.
    var word: String {
        switch self {
        case .ok: "Healthy"
        case .warn: "Degraded"
        case .bad: "Failing"
        case .idle: "Idle"
        case .run: "Running"
        }
    }
}

extension View {
    /// Numbers: monospaced digits so they do not jitter as they change.
    func num() -> some View { monospacedDigit() }
}
