import Foundation
import ReviewCore

/// The `cursor-agent` command line tool: where it is, whether it is logged in, and its model list (cached).
/// Nothing here prints or stores the account's name or e-mail.
enum CursorTool {
    private static let candidates = [".local/bin/cursor-agent", "/opt/homebrew/bin/cursor-agent", "/usr/local/bin/cursor-agent"]

    static var executable: String? {
        let home = NSHomeDirectory()
        return candidates.map { $0.hasPrefix("/") ? $0 : "\(home)/\($0)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// An absolute `node` for the guard script (the hook command runs with a minimal PATH).
    static var node: String? {
        let home = NSHomeDirectory()
        var list = ["/opt/homebrew/bin/node", "/usr/local/bin/node", "/usr/bin/node"]
        let nvm = home + "/.nvm/versions/node"
        if let versions = try? FileManager.default.contentsOfDirectory(atPath: nvm) {
            list += versions.sorted { $0.compare($1, options: .numeric) == .orderedDescending }.map { nvm + "/" + $0 + "/bin/node" }
        }
        return list.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    enum Availability: Equatable {
        case ready
        case missing
        case notLoggedIn
        case unsafeMode(String)

        /// Why the Cursor section of the menu is off; nil when it is usable.
        var reason: String? {
            switch self {
            case .ready: return nil
            case .missing: return "cursor-agent is not installed"
            case .notLoggedIn: return "Cursor is not logged in (run cursor-agent login)"
            case .unsafeMode: return "Cursor's approval mode is not Allowlist"
            }
        }
    }

    /// Blocks (runs `cursor-agent status`): call off the main thread.
    static func availability() -> Availability {
        guard let path = executable else { return .missing }
        if case .unsafe(let mode) = CursorRunner.approval(configData: try? Data(contentsOf: CursorRunner.globalConfigURL())) { return .unsafeMode(mode) }
        guard let result = runProcess(path, ["status"], environment: CursorRunner.environment(base: ProcessInfo.processInfo.environment), timeout: 20) else { return .notLoggedIn }
        let text = String(decoding: result.output, as: UTF8.self)
        return result.status == 0 && text.localizedCaseInsensitiveContains("logged in") && !text.localizedCaseInsensitiveContains("not logged in") ? .ready : .notLoggedIn
    }

    /// `cursor-agent models`, parsed; nil when it cannot be listed. Blocks.
    static func fetchModels() -> [CursorModel]? {
        guard let path = executable, let result = runProcess(path, ["models"], environment: CursorRunner.environment(base: ProcessInfo.processInfo.environment), timeout: 40), result.status == 0 else { return nil }
        let models = CursorModels.parse(String(decoding: result.output, as: UTF8.self))
        return models.isEmpty ? nil : models
    }

    /// Refreshes the cached list in the background when it is missing or a day old.
    static func refreshModels(force: Bool = false, then: (@Sendable ([CursorModel]) -> Void)? = nil) {
        if !force, let cache = CursorModelCache.load(), !cache.isStale() { return }
        DispatchQueue.global(qos: .utility).async {
            guard let models = fetchModels() else { return }
            CursorModelCache(fetchedAt: Date().timeIntervalSince1970, models: models).save()
            then?(models)
        }
    }
}
