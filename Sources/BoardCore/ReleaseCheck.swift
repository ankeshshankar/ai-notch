import Foundation

/// What the next release of a repository needs, from what changed on main since the last prod tag.
/// An app (Expo) ships as an OTA update unless something native changed; then it needs a store
/// build. A backend only reports migrations. It is a heuristic over file names and dependency
/// names: a verdict of "OTA" means nothing native was seen, not a proof (a fingerprint run is).
public enum ReleaseCheck {
    public enum Kind: String, Sendable { case app, api }

    public struct Delta: Equatable, Sendable {
        public var repo: String
        public var kind: Kind
        public var tag: String?
        public var ahead: Int
        public var files: [String]
        /// Added, removed or changed dependencies, from the package.json diffs.
        public var dependencyChanges: [String]
        public init(repo: String, kind: Kind, tag: String?, ahead: Int, files: [String], dependencyChanges: [String] = []) {
            self.repo = repo; self.kind = kind; self.tag = tag; self.ahead = ahead; self.files = files; self.dependencyChanges = dependencyChanges
        }
    }

    public enum Verdict: Equatable, Sendable {
        case noTag
        case upToDate
        /// Nothing native: ships as an OTA update.
        case ota(jsFiles: Int)
        /// Needs a store build; why, in a line each.
        case storeBuild(reasons: [String], nativeFiles: Int, jsFiles: Int)
        /// A backend: migrations among the changes (the files).
        case backend(migrations: [String])
    }

    static let nativeDependency = try! NSRegularExpression(pattern: #"^(expo|expo-.+|@expo/.+|react-native|react-native-.+|@react-native/.+|@react-native-.+|@shopify/react-native-skia|lottie-react-native|@sentry/react-native)$"#)
    /// Dependencies that carry no native code even though the name looks native.
    static let jsOnly: Set<String> = ["expo-constants-types", "react-native-url-polyfill", "@expo/vector-icons"]

    public static func isNativeDependency(_ name: String) -> Bool {
        !jsOnly.contains(name) && nativeDependency.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
    }

    /// The dependency names a package.json diff touches (a `+`/`-` line of `"name": "version"`
    /// under dependencies; the order of lines does not matter). Unique, sorted.
    public static func dependencyChanges(inDiff diff: String) -> [String] {
        var names: Set<String> = []
        let pattern = try! NSRegularExpression(pattern: #"^[+-]\s*"([@A-Za-z0-9/._-]+)":\s*"[^"]*",?\s*$"#)
        let notDeps: Set<String> = ["name", "version", "main", "private", "license", "description", "type", "scripts", "packageManager", "node", "npm", "pnpm", "yarn", "start", "test", "build", "lint"]
        for line in diff.split(separator: "\n") {
            let text = String(line)
            guard !text.hasPrefix("+++"), !text.hasPrefix("---"),
                  let match = pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 1), in: text) else { continue }
            let name = String(text[range])
            if !notDeps.contains(name) { names.insert(name) }
        }
        return names.sorted()
    }

    static func isNativeFile(_ path: String) -> Bool {
        let p = path.lowercased()
        let parts = p.split(separator: "/").map(String.init)
        if parts.contains("ios") || parts.contains("android") { return true }
        let file = parts.last ?? p
        if file == "podfile" || file == "podfile.lock" || file.hasSuffix(".podspec") || file.hasSuffix(".gradle") || file == "gradle.properties" { return true }
        if parts.first == "modules" || parts.contains("plugins") && (file.hasSuffix(".js") || file.hasSuffix(".ts")) { return true }
        if file == "app.json" || file.hasPrefix("app.config.") { return true }
        return false
    }

    static func isMigration(_ path: String) -> Bool {
        let p = path.lowercased()
        return p.contains("migrations/") || p.contains("migration/")
    }

    public static func verdict(_ delta: Delta) -> Verdict {
        guard delta.tag != nil else { return .noTag }
        guard delta.ahead > 0 else { return .upToDate }
        if delta.kind == .api { return .backend(migrations: delta.files.filter(isMigration)) }
        var reasons: [String] = []
        let native = delta.files.filter(isNativeFile)
        for file in native.prefix(2) { reasons.append("\(file) changed") }
        let nativeDeps = delta.dependencyChanges.filter(isNativeDependency)
        if !nativeDeps.isEmpty { reasons.insert("\(nativeDeps.prefix(3).joined(separator: ", ")) changed", at: 0) }
        let js = delta.files.count - native.count
        return reasons.isEmpty ? .ota(jsFiles: js) : .storeBuild(reasons: reasons, nativeFiles: native.count, jsFiles: max(0, js))
    }
}
