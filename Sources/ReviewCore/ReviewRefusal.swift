import Foundation

// A tool call the review asked for and Claude Code refused. One refusal does not make a run blind: it costs
// something only when the run cannot show it read every file. No AppKit, no network.

public enum Refusal {
    /// A short name for one refused call that never carries an argument or a value: the tool, a file tool's file name,
    /// and for Bash the program and its flags only ("Bash python3 -I -c").
    public static func describe(tool: String, input: [String: Any]) -> String {
        switch tool {
        case "Read", "Write", "Edit", "NotebookEdit":
            guard let path = input["file_path"] as? String ?? input["notebook_path"] as? String, !path.isEmpty else { return tool }
            return tool + " " + (path as NSString).lastPathComponent
        case "Bash":
            let words = (input["command"] as? String ?? "").split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).map(String.init)
            guard let program = words.first.map({ ($0 as NSString).lastPathComponent }), !program.isEmpty, !program.contains("=") else { return tool }
            var out = [program]
            for word in words.dropFirst().prefix(4) {
                guard word.hasPrefix("-"), word.count <= 12, !word.contains("="), !word.contains("'"), !word.contains("\"") else { break }
                out.append(word)
            }
            return tool + " " + out.joined(separator: " ")
        default:
            return tool
        }
    }

    /// The `permission_denials` of a result: tool names and call names, each once, in order.
    public static func parse(_ list: [[String: Any]]) -> (names: [String], detail: [String]) {
        var names: [String] = []
        var detail: [String] = []
        for entry in list {
            guard let name = entry["tool_name"] as? String else { continue }
            if !names.contains(name) { names.append(name) }
            let line = describe(tool: name, input: entry["tool_input"] as? [String: Any] ?? [:])
            if !detail.contains(line) { detail.append(line) }
        }
        return (names, detail)
    }
}

extension ReviewRecord {
    /// A refused call keeps the plain Approve off only while the run cannot show it read every file (no coverage,
    /// or files left unread). "Approve anyway" is never held back by a refusal: its confirm names it.
    public var refusalBlocksApprove: Bool {
        guard !(denied ?? []).isEmpty else { return false }
        guard let gate = mergeGate, gate.coverage != nil else { return true }
        return gate.unreadCount > 0
    }

    /// "Refused: Bash python3 -I -c. No file was left unread." (nil when nothing was refused).
    public var refusalText: String? {
        guard let names = denied, !names.isEmpty else { return nil }
        let what = (deniedDetail?.isEmpty == false ? deniedDetail! : names).joined(separator: ", ")
        let read: String
        if let gate = mergeGate, gate.coverage != nil {
            let unread = gate.unreadCount
            read = unread == 0 ? "No file was left unread." : "\(unread) file\(unread == 1 ? " was" : "s were") not read."
        } else {
            read = "The run did not say whether every file was read."
        }
        return "Refused: \(what). \(read)"
    }
}
