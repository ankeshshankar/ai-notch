// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "AINotch",
    platforms: [.macOS(.v26)],
    targets: [
        // The session-state model both executables share.
        .target(name: "NotchCore"),
        // Run by Claude Code and Cursor hooks: folds one hook event into the session's state file.
        .executableTarget(name: "ai-notch-hook", dependencies: ["NotchCore"]),
        // What the VPN helper and the app share: profile checks, the management protocol, the socket.
        .target(name: "VPNCore"),
        // The VPN helper: runs as root (a launch daemon), checks profiles and runs OpenVPN for the app.
        .executableTarget(name: "ai-notch-vpnd", dependencies: ["VPNCore"]),
        // The command line for the VPN helper and Claude Code's auto-connect hook.
        .executableTarget(name: "ai-notch-vpn", dependencies: ["VPNCore"]),
        // Dictation's logic without the UI: the clean-up rules, the Claude request and reply, the
        // hotkey gestures, the pasteboard round trip. Unit-tested (`swift test`).
        .target(name: "DictationCore"),
        .testTarget(name: "DictationCoreTests", dependencies: ["DictationCore"]),
        // The automatic review's logic without the UI: verdict parsing, the ledger that dedupes runs,
        // the approve gate, the headless command. Unit-tested (`swift test`).
        .target(name: "ReviewCore", dependencies: ["NotchCore"]),
        .testTarget(name: "ReviewCoreTests", dependencies: ["ReviewCore"]),
        // The Release board's logic without the UI: the four-finger tap detector, the dev cluster
        // schedule, the release verdict, Linear matching, PostHog flags, EAS update parsing and the
        // requests of its two actions. Unit-tested (`swift test`).
        .target(name: "BoardCore", dependencies: ["NotchCore"]),
        .testTarget(name: "BoardCoreTests", dependencies: ["BoardCore"]),
        // The dashboard's counting and grouping without the UI: agent totals, subagent lines, the git
        // branch of a session. Unit-tested (`swift test`).
        .target(name: "DashCore", dependencies: ["NotchCore"]),
        .testTarget(name: "NotchCoreTests", dependencies: ["NotchCore"]),
        .testTarget(name: "DashCoreTests", dependencies: ["DashCore", "NotchCore"]),
        // The notch app: reads the state files and draws them under the notch.
        .executableTarget(name: "AINotch", dependencies: ["NotchCore", "VPNCore", "DictationCore", "ReviewCore", "BoardCore", "DashCore"], linkerSettings: [.linkedLibrary("sqlite3")]),
    ],
    swiftLanguageModes: [.v5]
)
