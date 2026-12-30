import Foundation

/// The PostHog names that belong to the product the dashboard watches. From builds.json `app`:
/// `{"flagPrefix": "mobile-"}`; without it, flags starting with `app-`.
public struct AppBrand: Equatable, Sendable {
    public var flagPrefix = "app-"
    public init() {}

    public init(json: [String: Any]?) {
        if let v = json?["flagPrefix"] as? String, !v.isEmpty { flagPrefix = v }
    }
}
