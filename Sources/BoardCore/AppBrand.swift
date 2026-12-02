import Foundation

/// What the dashboard calls the product it watches, and the PostHog names that belong to it.
/// From builds.json `app`:
/// `{"name": "Mobile app", "flagPrefix": "mobile-", "flows": [{"label": "Orders placed", "events": ["order_created"]}]}`.
/// Without the part: a plain "App", flags starting with `app-`, and no key flows.
public struct AppBrand: Equatable, Sendable {
    public var name = "App"
    public var flagPrefix = "app-"
    public var flows: [AppQueries.Flow] = []
    public init() {}

    public init(json: [String: Any]?) {
        guard let json else { return }
        if let v = json["name"] as? String, !v.trimmingCharacters(in: .whitespaces).isEmpty { name = v }
        if let v = json["flagPrefix"] as? String, !v.isEmpty { flagPrefix = v }
        for item in json["flows"] as? [[String: Any]] ?? [] {
            guard let label = item["label"] as? String, !label.isEmpty,
                  let events = (item["events"] as? [String])?.filter({ !$0.isEmpty }), !events.isEmpty else { continue }
            flows.append(AppQueries.Flow(label: label, events: events))
        }
    }

    /// "Mobile app" -> "mobile app", for a sentence-style subtitle.
    public var lowercased: String { name.lowercased() }
}
