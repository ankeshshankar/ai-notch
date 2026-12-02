import Foundation

/// What a click on the board would send, built here so a test can read it and the confirm sheet
/// can name it. Nothing in this file sends anything.
public enum BoardActions {
    /// Re-running a Bitbucket pipeline: a new run on the same branch (and custom pipeline, when
    /// the old run was one). Bitbucket cannot trigger a pull-request pipeline through the API,
    /// so a PR run starts the branch's own pipeline.
    public struct Rerun: Equatable, Sendable {
        public var workspace: String
        public var repo: String
        public var branch: String
        /// The custom pipeline's name, when the old run was one.
        public var custom: String?

        public init(workspace: String, repo: String, branch: String, custom: String? = nil) {
            self.workspace = workspace; self.repo = repo; self.branch = branch; self.custom = custom
        }

        /// "custom: eas-preview" → "eas-preview"; any other selector → nil.
        public init(workspace: String, repo: String, branch: String, selector: String?) {
            let custom = selector.flatMap { $0.hasPrefix("custom:") ? String($0.dropFirst(7)).trimmingCharacters(in: .whitespaces) : nil }
            self.init(workspace: workspace, repo: repo, branch: branch, custom: custom?.isEmpty == false ? custom : nil)
        }

        public var path: String { "/repositories/\(workspace)/\(repo)/pipelines" }
        public var body: [String: Any] {
            var target: [String: Any] = ["type": "pipeline_ref_target", "ref_type": "branch", "ref_name": branch]
            if let custom { target["selector"] = ["type": "custom", "pattern": custom] }
            return ["target": target]
        }
        public var bodyJSON: String { (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? "{}" }
        /// The words on the confirm sheet.
        public var summary: String { "Run \(custom.map { "custom pipeline \($0)" } ?? "the pipeline") of \(workspace)/\(repo) on branch \(branch)" }
    }

    /// Rolling an update back: publish the previous group again on the channel's branch.
    public struct Rollback: Equatable, Sendable {
        public var channel: String
        public var branch: String
        public var fromGroup: String
        public var toGroup: String

        public init(channel: String, branch: String, fromGroup: String, toGroup: String) {
            self.channel = channel; self.branch = branch; self.fromGroup = fromGroup; self.toGroup = toGroup
        }

        /// The eas-cli arguments (no secret in them: the token goes in EXPO_TOKEN).
        public var arguments: [String] {
            ["update:republish", "--group", toGroup, "--destination-channel", channel, "--non-interactive", "--json"]
        }
        public var summary: String { "Republish group \(toGroup.prefix(8)) on channel \(channel) (branch \(branch)), replacing \(fromGroup.prefix(8))" }
    }
}

/// ⌘K: every token must appear in the item's text, in any order, ignoring case.
public enum BoardSearch {
    public static func matches(_ query: String, in text: String) -> Bool {
        let tokens = query.lowercased().split(whereSeparator: { $0 == " " }).map(String.init)
        guard !tokens.isEmpty else { return true }
        let haystack = text.lowercased()
        return tokens.allSatisfy { haystack.contains($0) }
    }
}
