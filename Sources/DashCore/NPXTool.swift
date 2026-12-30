import CryptoKit
import Foundation

/// A command-line tool pinned to one version that npx has already installed. `npx -y tool@1.2.3` keeps it in
/// `~/.npm/_npx/<folder>` and starts npm each time only to find it there again; run from that folder, the same
/// tool does the same work without npm. Nothing here installs: with no such folder, npx is run, and it installs.
public struct NPXTool: Sendable {
    public var package: String
    public var version: String
    /// The command the package puts in `node_modules/.bin`.
    public var command: String

    public init(package: String, version: String, command: String) {
        self.package = package; self.version = version; self.command = command
    }

    /// What npx is asked for: "eas-cli@27.11.0".
    public var spec: String { "\(package)@\(version)" }

    /// npx's folder name for it: the start of the SHA-512 of what it was asked for.
    public var folderName: String {
        SHA512.hash(data: Data(spec.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// The installed command, or nil when it is not there, cannot be run, or is another version.
    public func installed(npmFolder: URL) -> String? {
        let modules = npmFolder.appendingPathComponent("_npx/\(folderName)/node_modules")
        let tool = modules.appendingPathComponent(".bin/\(command)").path
        guard FileManager.default.isExecutableFile(atPath: tool),
              let data = try? Data(contentsOf: modules.appendingPathComponent("\(package)/package.json")),
              let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any], info["version"] as? String == version else { return nil }
        return tool
    }

    /// The tool stopped because a file of its own is missing (a half-finished install), not because of its work.
    public static func isBroken(errors: String) -> Bool {
        errors.contains("Cannot find module") || errors.contains("MODULE_NOT_FOUND") || errors.contains("Cannot find package")
    }
}
