import Foundation

/// A feature flag's rollout in one PostHog project.
public struct FlagRollout: Equatable, Sendable {
    public var key: String
    public var active: Bool
    /// 0...100: the widest condition group's rollout (a group without a percentage is 100).
    public var percent: Int
    public init(key: String, active: Bool = true, percent: Int) { self.key = key; self.active = active; self.percent = percent }
}

public enum PostHogFlags {
    public static let prefix = AppBrand().flagPrefix

    /// The flags starting with `prefix` (builds.json `app.flagPrefix`) of a `/feature_flags/` answer, sorted by key.
    public static func parse(_ data: Data, prefix: String = prefix) -> [FlagRollout]? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let results = root["results"] as? [[String: Any]] else { return nil }
        return results.compactMap { flag -> FlagRollout? in
            guard let key = flag["key"] as? String, key.hasPrefix(prefix), flag["deleted"] as? Bool != true else { return nil }
            let active = flag["active"] as? Bool ?? false
            let groups = ((flag["filters"] as? [String: Any])?["groups"] as? [[String: Any]]) ?? []
            let widest = groups.map { group -> Double in
                if let p = group["rollout_percentage"] as? Double { return p }
                if let p = group["rollout_percentage"] as? Int { return Double(p) }
                return 100
            }.max() ?? 0
            return FlagRollout(key: key, active: active, percent: active ? Int(widest.rounded()) : 0)
        }.sorted { $0.key < $1.key }
    }
}
