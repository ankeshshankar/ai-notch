import Combine

/// "Open the alert": opens the Production page with that alert first and marked. The page takes the wish once it can be
/// seen (ProductionPage.swift), the way `AgentsAim` works for the Agents page.
@MainActor
final class ProductionAim: ObservableObject {
    static let shared = ProductionAim()

    /// The card to show: "m12" a monitor, "i7" an incident.
    @Published private(set) var wish: String?

    /// `alert`: the id the notch knows it by ("m:12", `WorkAlert`); nil opens the page as it is.
    static func open(_ alert: String?) {
        shared.wish = alert.map(card)
        DashboardController.shared.show(pane: .production)
    }
    nonisolated static func card(_ alert: String) -> String { alert.replacing(":", with: "", maxReplacements: 1) }
    /// The wish, once.
    func take() -> String? { defer { if wish != nil { wish = nil } }; return wish }

    /// The alert aimed at comes first, so it is one of those the page shows.
    nonisolated static func ordered(_ cards: [ProductionState.Card], aimed: String?) -> [ProductionState.Card] {
        guard let aimed, let at = cards.firstIndex(where: { $0.id == aimed }), at > 0 else { return cards }
        var out = cards
        out.insert(out.remove(at: at), at: 0)
        return out
    }
}
