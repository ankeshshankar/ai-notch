import Foundation

/// Whether a change in an app (Expo) is native, so that it needs a store build and cannot go out as an update.
/// It goes by file names and dependency names: "not native" means nothing native was seen, not a proof (a
/// fingerprint run is).
public enum ReleaseCheck {
    public enum Kind: String, Sendable { case app, api }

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

    public static func isNativeFile(_ path: String) -> Bool {
        let p = path.lowercased()
        let parts = p.split(separator: "/").map(String.init)
        if parts.contains("ios") || parts.contains("android") { return true }
        let file = parts.last ?? p
        if file == "podfile" || file == "podfile.lock" || file.hasSuffix(".podspec") || file.hasSuffix(".gradle") || file == "gradle.properties" { return true }
        if parts.first == "modules" || parts.contains("plugins") && (file.hasSuffix(".js") || file.hasSuffix(".ts")) { return true }
        if file == "app.json" || file.hasPrefix("app.config.") { return true }
        return false
    }
}
