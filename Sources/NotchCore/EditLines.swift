import Foundation

/// The lines an Edit or Write call changed, counted from the call itself. A subagent's transcript holds its calls
/// and their text results but no recorded patch, so without this everything subagents write counts as nothing.
/// Only what the call states is counted: a Write over an existing file (its earlier text is not in the
/// transcript) and files written by shell commands are left out, never estimated.
public enum EditLines {
    public struct Call: Codable, Equatable, Sendable {
        public var file: String
        public var added: Int
        public var removed: Int
        /// A Write: its lines count only when the result says the file was created.
        public var isWrite: Bool
        public init(file: String, added: Int, removed: Int, isWrite: Bool) { self.file = file; self.added = added; self.removed = removed; self.isWrite = isWrite }
    }

    /// The change a tool call asks for; nil when it is no Edit or Write, or names no file.
    public static func call(tool: String?, input: [String: Any]) -> Call? {
        guard let file = (input["file_path"] ?? input["path"]) as? String, file.hasPrefix("/") else { return nil }
        switch tool {
        case "Edit":
            guard let old = input["old_string"] as? String, let new = input["new_string"] as? String else { return nil }
            let (a, r) = diff(old, new)
            return Call(file: file, added: a, removed: r, isWrite: false)
        case "Write":
            guard let content = input["content"] as? String else { return nil }
            return Call(file: file, added: lines(of: content), removed: 0, isWrite: true)
        default: return nil
        }
    }

    /// Whether the call's result makes it count. `text` is the result's own text.
    public static func counts(_ call: Call, isError: Bool, text: String) -> Bool {
        guard !isError else { return false }
        return call.isWrite ? text.hasPrefix("File created successfully") : text.hasPrefix("The file ") && text.contains(" has been updated")
    }

    /// The lines of a new file, as git counts them (a last line's newline starts no further line).
    public static func lines(of content: String) -> Int {
        guard !content.isEmpty else { return 0 }
        let n = content.split(separator: "\n", omittingEmptySubsequences: false).count
        return content.hasSuffix("\n") ? n - 1 : n
    }

    /// Added and removed lines from `old` to `new`, in the shortest diff.
    public static func diff(_ old: String, _ new: String) -> (added: Int, removed: Int) {
        let a = old.isEmpty ? [] : old.split(separator: "\n", omittingEmptySubsequences: false)
        let b = new.split(separator: "\n", omittingEmptySubsequences: false)
        let change = b.difference(from: a)
        return (change.insertions.count, change.removals.count)
    }

    /// The tool results in a transcript line's content: call id, whether it failed, its text.
    public static func results(_ content: Any?) -> [(id: String, isError: Bool, text: String)] {
        (content as? [[String: Any]] ?? []).compactMap { block in
            guard block["type"] as? String == "tool_result", let id = block["tool_use_id"] as? String else { return nil }
            let text = block["content"] as? String ?? (block["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
            return (id, block["is_error"] as? Bool ?? false, text)
        }
    }
}
