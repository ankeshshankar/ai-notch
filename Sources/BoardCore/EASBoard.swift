import Foundation

/// An EAS Update group: what one publish put on a branch (iOS and Android share its group id).
public struct EASUpdateGroup: Equatable, Sendable, Identifiable {
    public var group: String
    public var branch: String
    public var message: String
    public var runtimeVersion: String
    public var platforms: [String]
    public var createdAt: Double
    public var commit: String?
    public var isRollback: Bool
    /// Other groups merged into this row (the same publish, one group per platform).
    public var alsoGroups: [String] = []
    public var id: String { group }
    public init(group: String, branch: String, message: String, runtimeVersion: String, platforms: [String], createdAt: Double, commit: String?, isRollback: Bool, alsoGroups: [String] = []) {
        self.alsoGroups = alsoGroups
        self.group = group; self.branch = branch; self.message = message; self.runtimeVersion = runtimeVersion
        self.platforms = platforms; self.createdAt = createdAt; self.commit = commit; self.isRollback = isRollback
    }
}

public struct EASSubmissionInfo: Equatable, Sendable, Identifiable {
    public var id: String
    public var platform: String
    public var status: String
    public var version: String?
    public var buildNumber: String?
    public var createdAt: Double
    public var error: String?
    public init(id: String, platform: String, status: String, version: String? = nil, buildNumber: String? = nil, createdAt: Double, error: String? = nil) {
        self.id = id; self.platform = platform; self.status = status; self.version = version
        self.buildNumber = buildNumber; self.createdAt = createdAt; self.error = error
    }
}

/// Users, launches and crashes of one channel and runtime, with the CLI's own wording of labels.
public struct EASInsightsSummary: Equatable, Sendable {
    public var users: Int
    public var launches: Int
    public var crashes: Int
    public var crashPercent: Double { launches > 0 ? Double(crashes) / Double(launches) * 100 : 0 }
    public init(users: Int, launches: Int, crashes: Int) { self.users = users; self.launches = launches; self.crashes = crashes }
}

public enum EASBoard {
    static func seconds(_ iso: String?) -> Double? {
        guard let iso else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: iso) { return d.timeIntervalSince1970 }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: iso)?.timeIntervalSince1970
    }

    public static let updatesQuery = """
    query BoardUpdates($appId: String!, $branches: Int!, $updates: Int!) { app { byId(appId: $appId) { id
      updateChannels(offset: 0, limit: $branches) { id name updateBranches(offset: 0, limit: 1) { id name } }
      updateBranches(offset: 0, limit: $branches) { id name updates(offset: 0, limit: $updates) { id group message runtimeVersion platform createdAt gitCommitHash isRollBackToEmbedded } } } } }
    """

    public static let submissionsQuery = """
    query BoardSubmissions($appId: String!, $limit: Int!) { app { byId(appId: $appId) { id
      submissions(filter: {}, offset: 0, limit: $limit) { id status platform createdAt error { errorCode message } submittedBuild { appVersion appBuildVersion } } } } }
    """

    public static let channelInsightsQuery = """
    query BoardChannelInsights($appId: String!, $channelName: String!, $runtimeVersion: String!, $timespan: InsightsTimespan!) { app { byId(appId: $appId) { id
      updateChannelByName(name: $channelName) { id name runtimeInsights { id
        embeddedUpdateTotalUniqueUsers(runtimeVersion: $runtimeVersion, timespan: $timespan)
        mostPopularUpdates(runtimeVersion: $runtimeVersion, timespan: $timespan) { id group insights { id totalUniqueUsers(timespan: $timespan) } }
        cumulativeMetricsOverTime(runtimeVersion: $runtimeVersion, timespan: $timespan) { metricsAtLastTimestamp { id label data } } } } } } }
    """

    /// The groups on every branch, newest first. `data` is the GraphQL `data` object.
    public static func parseUpdateGroups(_ data: [String: Any]) -> [EASUpdateGroup]? {
        guard let branches = ((data["app"] as? [String: Any])?["byId"] as? [String: Any])?["updateBranches"] as? [[String: Any]] else { return nil }
        var groups: [String: EASUpdateGroup] = [:]
        for branch in branches {
            let name = branch["name"] as? String ?? ""
            for update in (branch["updates"] as? [[String: Any]] ?? []) {
                guard let group = update["group"] as? String else { continue }
                let platform = (update["platform"] as? String) ?? ""
                if var existing = groups[group] {
                    if !platform.isEmpty, !existing.platforms.contains(platform) { existing.platforms.append(platform) }
                    groups[group] = existing
                } else {
                    groups[group] = EASUpdateGroup(group: group, branch: name, message: update["message"] as? String ?? "",
                                                   runtimeVersion: update["runtimeVersion"] as? String ?? "", platforms: platform.isEmpty ? [] : [platform],
                                                   createdAt: seconds(update["createdAt"] as? String) ?? 0, commit: (update["gitCommitHash"] as? String).map { String($0.prefix(7)) },
                                                   isRollback: update["isRollBackToEmbedded"] as? Bool ?? false)
                }
            }
        }
        return groups.values.sorted { $0.createdAt > $1.createdAt }
    }

    /// One row per publish: groups on the same branch with the same message and commit, made within ten minutes
    /// of each other, are one (iOS and Android published apart); their platforms add up.
    public static func collapse(_ groups: [EASUpdateGroup]) -> [EASUpdateGroup] {
        var out: [EASUpdateGroup] = []
        for g in groups.sorted(by: { $0.createdAt > $1.createdAt }) {
            if let i = out.firstIndex(where: { $0.branch == g.branch && $0.message == g.message && $0.commit == g.commit && $0.isRollback == g.isRollback && abs($0.createdAt - g.createdAt) <= 600 }) {
                for p in g.platforms where !out[i].platforms.contains(p) { out[i].platforms.append(p) }
                out[i].alsoGroups.append(g.group)
            } else {
                out.append(g)
            }
        }
        return out
    }

    /// Which branch a channel points at (the channel's first branch), channel name → branch name.
    public static func channelBranches(_ data: [String: Any]) -> [String: String] {
        let channels = (((data["app"] as? [String: Any])?["byId"] as? [String: Any])?["updateChannels"] as? [[String: Any]]) ?? []
        var out: [String: String] = [:]
        for channel in channels {
            guard let name = channel["name"] as? String, let branch = (channel["updateBranches"] as? [[String: Any]])?.first?["name"] as? String else { continue }
            out[name] = branch
        }
        return out
    }

    public static func parseSubmissions(_ data: [String: Any]) -> [EASSubmissionInfo]? {
        guard let list = ((data["app"] as? [String: Any])?["byId"] as? [String: Any])?["submissions"] as? [[String: Any]] else { return nil }
        return list.compactMap { item in
            guard let id = item["id"] as? String, let status = item["status"] as? String, let platform = item["platform"] as? String else { return nil }
            let build = item["submittedBuild"] as? [String: Any]
            return EASSubmissionInfo(id: id, platform: platform, status: status, version: build?["appVersion"] as? String,
                                     buildNumber: build?["appBuildVersion"] as? String, createdAt: seconds(item["createdAt"] as? String) ?? 0,
                                     error: (item["error"] as? [String: Any])?["message"] as? String)
        }.sorted { $0.createdAt > $1.createdAt }
    }

    /// Users, launches and crashes from a channel-insights answer; labels are matched by word
    /// ("Launches", "Crashes"), a series' last value counts, and several platforms add up.
    public static func parseChannelInsights(_ data: [String: Any]) -> EASInsightsSummary? {
        guard let channel = ((data["app"] as? [String: Any])?["byId"] as? [String: Any])?["updateChannelByName"] as? [String: Any],
              let insights = channel["runtimeInsights"] as? [String: Any] else { return nil }
        func number(_ value: Any?) -> Double {
            if let n = value as? Double { return n }
            if let n = value as? Int { return Double(n) }
            if let list = value as? [Any] { return list.map { number($0) }.reduce(0, +) }
            return 0
        }
        let embedded = number(insights["embeddedUpdateTotalUniqueUsers"])
        let ota = (insights["mostPopularUpdates"] as? [[String: Any]] ?? []).map { number(($0["insights"] as? [String: Any])?["totalUniqueUsers"]) }.reduce(0, +)
        var launches = 0.0, crashes = 0.0
        let metrics = ((insights["cumulativeMetricsOverTime"] as? [String: Any])?["metricsAtLastTimestamp"] as? [[String: Any]]) ?? []
        for metric in metrics {
            let label = (metric["label"] as? String ?? "").lowercased()
            if label.contains("crash") { crashes += number(metric["data"]) }
            else if label.contains("launch") { launches += number(metric["data"]) }
        }
        return EASInsightsSummary(users: Int(embedded + ota), launches: Int(launches), crashes: Int(crashes))
    }

    /// The group an update would go back to: the next older group on the same branch and runtime.
    public static func previousGroup(of group: EASUpdateGroup, in groups: [EASUpdateGroup]) -> EASUpdateGroup? {
        groups.filter { $0.branch == group.branch && $0.runtimeVersion == group.runtimeVersion && $0.createdAt < group.createdAt && !$0.isRollback }
            .max { $0.createdAt < $1.createdAt }
    }
}
