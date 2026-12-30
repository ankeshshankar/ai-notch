import Foundation

/// What a repository is called on every page: its own name as words, so "mobile-app" is "Mobile app" and "my-api" is
/// "My API". It asks nothing but the name, so two pages can never call one repository two things.
enum RepoName {
    private static let fixed = ["api": "API", "ui": "UI", "ai": "AI", "sdk": "SDK", "cli": "CLI", "ios": "iOS", "macos": "macOS", "tv": "TV", "vpn": "VPN", "db": "DB"]

    /// `name` may be "workspace/repository".
    static func shown(_ name: String) -> String {
        let own = name.split(separator: "/").last.map(String.init) ?? name
        let words = own.split { $0 == "-" || $0 == "_" || $0 == " " }.map { fixed[$0.lowercased()] ?? String($0) }
        // One that is not made of parts is spelled as its owner spells it, but for the first letter.
        guard let first = words.first else { return own }
        let isFixed = fixed.values.contains(first) || first.contains(".") || first.dropFirst().contains(where: \.isUppercase)
        return ([isFixed ? first : first.prefix(1).uppercased() + first.dropFirst()] + words.dropFirst()).joined(separator: " ")
    }

    /// For a search: "mobile-app" and "Mobile app" both find it.
    static func words(_ query: String) -> [String] { query.lowercased().split { $0.isWhitespace || $0 == "-" || $0 == "_" }.map(String.init) }
}
