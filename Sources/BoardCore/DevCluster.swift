import Foundation

/// The dev cluster's night schedule, from builds.json `devCluster`:
/// `{"name": "acme-dev", "offFrom": "21:30", "offTo": "08:30", "timeZone": "Europe/London", "url": "https://…"}`.
/// Without the part the tile is hidden; `"enabled": false` hides it too. `url` is an
/// optional address to ask (a plain request, no credentials) to see whether it answers.
public struct DevClusterConfig: Equatable, Sendable {
    public var name = "dev cluster"
    public var offFrom = "21:30"
    public var offTo = "08:30"
    public var timeZone = "UTC"
    public var url: String?
    public var enabled = false
    public init() {}

    public init(json: [String: Any]?) {
        guard let json else { return }
        enabled = true
        if let v = json["name"] as? String, !v.isEmpty { name = v }
        if let v = json["offFrom"] as? String, DevClusterSchedule.minutes(v) != nil { offFrom = v }
        if let v = json["offTo"] as? String, DevClusterSchedule.minutes(v) != nil { offTo = v }
        if let v = json["timeZone"] as? String, TimeZone(identifier: v) != nil { timeZone = v }
        if let v = json["url"] as? String, !v.isEmpty { url = v }
        if let v = json["enabled"] as? Bool { enabled = v }
    }
}

public enum DevClusterSchedule {
    public struct State: Equatable, Sendable {
        public var isOn: Bool
        /// When it next turns off (while on) or on (while off).
        public var changesAt: Date
        public var minutesLeft: Int
    }

    /// "21:30" → minutes after midnight.
    public static func minutes(_ text: String) -> Int? {
        let parts = text.split(separator: ":")
        guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]), (0..<24).contains(h), (0..<60).contains(m) else { return nil }
        return h * 60 + m
    }

    public static func state(_ config: DevClusterConfig, at date: Date) -> State {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: config.timeZone) ?? .current
        let from = minutes(config.offFrom) ?? 1290, to = minutes(config.offTo) ?? 510
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let now = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        // The off window may wrap midnight (21:30 → 08:30).
        let off = from <= to ? (now >= from && now < to) : (now >= from || now < to)
        let target = off ? to : from
        var delta = target - now
        if delta <= 0 { delta += 24 * 60 }
        let startOfMinute = date.timeIntervalSince1970 - date.timeIntervalSince1970.truncatingRemainder(dividingBy: 60)
        return State(isOn: !off, changesAt: Date(timeIntervalSince1970: startOfMinute + Double(delta) * 60), minutesLeft: delta)
    }

    /// "9 h 48 m left", "35 m left".
    public static func left(_ minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) m left" : "\(minutes) m left"
    }
}
