import Foundation

/// Pure logic of the Builds & updates pane: what each change needs (an update or a new store build), updates
/// grouped by channel with the runtime in plain words, a failed build's reason in one line, and the headline
/// of what production runs now.
public enum BuildsBoard {
    // MARK: Update or build

    /// One commit on main that production does not have.
    public struct Change: Equatable, Sendable, Identifiable {
        public var sha: String
        public var subject: String
        public var files: [String]
        public var dependencyChanges: [String]
        public var id: String { sha }
        public init(sha: String, subject: String, files: [String], dependencyChanges: [String] = []) {
            self.sha = sha; self.subject = subject; self.files = files; self.dependencyChanges = dependencyChanges
        }
    }

    public enum Need: Equatable, Sendable {
        /// Only JavaScript or assets changed: it can go out as an update.
        case update
        /// Native code or a native dependency changed: it needs a new store build; why, in a few words.
        case build(why: String)
    }

    /// What one commit needs, from its native files and native dependencies (`ReleaseCheck`).
    public static func need(of change: Change) -> Need {
        if let dep = change.dependencyChanges.first(where: ReleaseCheck.isNativeDependency) { return .build(why: "\(dep) changed") }
        if let file = change.files.first(where: ReleaseCheck.isNativeFile) { return .build(why: "\(file) changed") }
        return .update
    }

    /// "5 can go out as an update. 1 needs a new build because it changes native code."
    public static func summary(_ needs: [Need]) -> String {
        let builds = needs.filter { if case .build = $0 { return true } else { return false } }.count
        let updates = needs.count - builds
        var parts: [String] = []
        if updates > 0 { parts.append("\(updates) can go out as an update.") }
        if builds > 0 { parts.append("\(builds) \(builds == 1 ? "needs" : "need") a new build because \(builds == 1 ? "it changes" : "they change") native code.") }
        return parts.joined(separator: " ")
    }

    // MARK: Updates by channel

    public struct ChannelSummary: Equatable, Sendable, Identifiable {
        public var channel: String
        public var runtime: String?
        public var updates: [EASUpdateGroup]
        public var id: String { channel }
    }

    /// Every channel with the updates on its branch, newest first; production first, then by name. A branch with no
    /// channel is listed under its own name.
    public static func channels(updates: [EASUpdateGroup], channelBranches: [String: String]) -> [ChannelSummary] {
        var names = Set(channelBranches.keys)
        let mapped = Set(channelBranches.values)
        for u in updates where !mapped.contains(u.branch) { names.insert(u.branch) }
        let out = names.map { name -> ChannelSummary in
            let branch = channelBranches[name] ?? name
            let list = updates.filter { $0.branch == branch }.sorted { $0.createdAt > $1.createdAt }
            return ChannelSummary(channel: name, runtime: list.first?.runtimeVersion, updates: list)
        }
        return out.sorted { a, b in
            if (a.channel == "production") != (b.channel == "production") { return a.channel == "production" }
            return a.channel < b.channel
        }
    }

    /// What a runtime version means, in plain words.
    public static func runtimeWords(_ runtime: String?) -> String {
        guard let runtime, !runtime.isEmpty else { return "No updates yet." }
        return "Runtime \(runtime) is the native code these updates were made for. They reach only app builds with the same runtime."
    }

    // MARK: Failed builds

    /// One line for why a build failed: the first sentence of Expo's message, short; the code when there is no text.
    public static func failureReason(code: String?, message: String?) -> String? {
        let first = message?.split(whereSeparator: \.isNewline).first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
        if !first.isEmpty { return first.count > 90 ? String(first.prefix(88)) + "\u{2026}" : first }
        guard let code, !code.isEmpty else { return nil }
        return code.replacingOccurrences(of: "_", with: " ").lowercased().capitalized
    }

    // MARK: Production headline

    public struct ProdBuild: Equatable, Sendable {
        public var platform: String
        public var version: String?
        public var buildNumber: String?
        public var at: Double
        public init(platform: String, version: String?, buildNumber: String?, at: Double) { self.platform = platform; self.version = version; self.buildNumber = buildNumber; self.at = at }
    }

    /// "Production is on 1.0.0" and "iOS build 12 · Android build 9 · 3 updates since, the latest 2 h ago".
    /// `builds` are the finished production-profile builds; `updateTimes` the production updates.
    public static func headline(builds: [ProdBuild], updateTimes: [Double], now: Double, ago: (Double) -> String) -> (title: String, detail: String) {
        var latest: [String: ProdBuild] = [:]
        for b in builds where (latest[b.platform.lowercased()]?.at ?? 0) < b.at { latest[b.platform.lowercased()] = b }
        guard let newest = latest.values.max(by: { $0.at < $1.at }) else { return ("Production", "No finished production build read") }
        let title = newest.version.map { "Production is on \($0)" } ?? "Production"
        var parts: [String] = []
        for (key, name) in [("ios", "iOS"), ("android", "Android")] {
            if let b = latest[key] { parts.append(b.buildNumber.map { "\(name) build \($0)" } ?? name) }
        }
        let since = updateTimes.filter { $0 > newest.at }
        if !since.isEmpty, let last = since.max() {
            parts.append("\(since.count) \(since.count == 1 ? "update" : "updates") since, the latest \(ago(last))")
        } else { parts.append("no updates since") }
        return (title, parts.joined(separator: " \u{00B7} "))
    }
}
