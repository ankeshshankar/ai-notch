import Foundation

/// Auto mode: the VPN comes up when a command needs it and goes down when it has been idle.
public struct AutoSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var idleMinutes: Int
    public static let standard = AutoSettings(enabled: true, idleMinutes: 10)
    public init(enabled: Bool, idleMinutes: Int) {
        self.enabled = enabled
        self.idleMinutes = min(max(idleMinutes, 1), 240)
    }
}

/// What the helper reports about auto mode (the notch shows it).
public struct AutoStatus: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var idleMinutes: Int
    /// A manual Connect holds the VPN up until a manual Disconnect.
    public var manual: Bool
    /// Why auto mode connected ("mongo", a hostname), when it did.
    public var reason: String?
    /// Seconds until an idle disconnect; nil when it does not apply (manual, full tunnel, not up).
    public var idleSecondsLeft: Int?
    public init(enabled: Bool, idleMinutes: Int, manual: Bool, reason: String?, idleSecondsLeft: Int?) {
        self.enabled = enabled
        self.idleMinutes = idleMinutes
        self.manual = manual
        self.reason = reason
        self.idleSecondsLeft = idleSecondsLeft
    }
}

/// Does a shell command need the VPN? Pure, so the hook stays fast: no network, only text.
public enum AutoMatch {
    private static let tools = "mongosh|mongo|mongodump|mongorestore|mongoexport|mongoimport|mongostat|mongotop|mongofiles"
    private static let runners: Set<String> = ["node", "nodejs", "tsx", "ts-node", "bun", "deno", "python", "python3", "npx", "ts-node-esm"]

    /// The reason ("mongo", or the host) the command needs the VPN; nil when it does not.
    /// `hosts` is the user's list; `cwd` finds a script a runner is given.
    public static func reason(command: String, hosts: [String], cwd: String?) -> String? {
        let lower = command.lowercased()
        for host in hosts where !host.contains("/") {
            if lower.contains(host) { return host }
            // A cluster name stands for its shard hosts: "shop-dev.ab12cd.mongodb.net" and
            // "shop-dev-shard-00-01.ab12cd.mongodb.net" share "ab12cd.mongodb.net".
            if host.hasSuffix(".mongodb.net") {
                let labels = host.split(separator: ".")
                if labels.count >= 4, lower.contains(labels.suffix(3).joined(separator: ".")) { return "mongo" }
            }
        }
        if lower.range(of: "(^|[;&|(`\\n]\\s*)(\\w+=\\S*\\s+)*(sudo\\s+)?(\(tools))(\\s|$)", options: .regularExpression) != nil { return "mongo" }
        if mentionsMongoVariable(command) { return "mongo" }
        // A script handed to node, tsx and the like that reads one of those variables.
        if let script = scriptPath(in: command, cwd: cwd), let text = read(script), mentionsMongoVariable(text) { return "mongo" }
        return nil
    }

    static func mentionsMongoVariable(_ text: String) -> Bool {
        text.range(of: "\\b(MONGODB_URI\\w*|MONGO_URL\\w*|\\w*MONGO\\w*_(URI|URL))\\b", options: .regularExpression) != nil
    }

    private static func scriptPath(in command: String, cwd: String?) -> String? {
        let words = command.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard let at = words.firstIndex(where: { runners.contains(($0 as NSString).lastPathComponent) }) else { return nil }
        for word in words[(at + 1)...] where !word.hasPrefix("-") && !word.contains("=") {
            let path = word.hasPrefix("/") ? word : (cwd ?? FileManager.default.currentDirectoryPath) + "/" + word
            if FileManager.default.fileExists(atPath: path) { return path }
        }
        return nil
    }

    private static func read(_ path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 256 * 1024) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
