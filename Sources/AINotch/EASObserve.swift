import DashCore
import Foundation

/// Expo's own tool, for the numbers only it can read (the observe commands). Version 27 on purpose, never the
/// installed global one, which is older than those commands. The copy npx installed is run directly; npx itself
/// only when that copy is missing or broken, and it then installs it.
enum EASObserve {
    static let tool = NPXTool(package: "eas-cli", version: "27.11.0", command: "eas")

    /// One command's output for a project, or nil when it failed. Blocks: never on the main thread.
    struct Reader {
        let project: String
        let npx: String?
        /// The copy npx installed.
        let direct: String?
        let environment: [String: String]
        let folder: URL

        /// Whether there is a tool to run at all.
        var canRun: Bool { npx != nil || direct != nil }

        func read(_ command: String, days: Int, _ extra: [String] = []) -> Data? {
            let arguments = [command, "--project-id", project, "--days", "\(days)", "--json", "--non-interactive"] + extra
            func run(_ path: String, _ arguments: [String]) -> ProcessResult? {
                runProcess(path, arguments, environment: environment, directory: folder, timeout: 120)
            }
            if let direct, let result = run(direct, arguments), npx == nil || !NPXTool.isBroken(errors: result.errors) {
                return result.status == 0 ? result.output : nil
            }
            guard let npx, let result = run(npx, ["-y", EASObserve.tool.spec] + arguments), result.status == 0 else { return nil }
            return result.output
        }
    }
}

extension EASObserve.Reader {
    /// This Mac's tool, for the project in builds.json; nil without one.
    init?() {
        guard let eas = EASConfig.settings else { return nil }
        EASConfig.ensureFolder()
        self.init(project: eas.projectId,
                  npx: EASConfig.path.split(separator: ":").map { "\($0)/npx" }.first { FileManager.default.isExecutableFile(atPath: $0) },
                  direct: EASObserve.tool.installed(npmFolder: EASConfig.home.appendingPathComponent(".npm")),
                  environment: EASConfig.environment(token: EASConfig.readToken()), folder: EASConfig.folder)
    }
}
