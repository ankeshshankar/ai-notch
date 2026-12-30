import CryptoKit
import Foundation

/// One plain-English line for a running command, from three sources in order: the description Claude
/// Code gave the Bash call (kept by the hook, matched to the process by a hash of the command), a small
/// table of well-known tools, else nothing. No model is called. The line never carries argument values,
/// environment values or URLs: a description is cleaned word by word, a rule names only the tool.
public struct CommandNote: Codable, Equatable, Sendable {
    /// `CommandPlain.key(command:)`; the command itself is never stored.
    public var key: String
    public var text: String
    public var at: Double
    public init(key: String, text: String, at: Double) { self.key = key; self.text = text; self.at = at }
}

public enum CommandPlain {
    /// Notes kept per session.
    public static let keep = 40

    /// A command as the process list shows it: its lines trimmed and joined with " ⏎ ".
    public static func normalize(_ command: String) -> String {
        command.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " \u{23CE} ")
    }

    /// A short hash of the normalized command: enough to match a process to its call, not to read it back.
    public static func key(command: String) -> String {
        SHA256.hash(data: Data(normalize(command).utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// The description, cut to a plain line: words that look like a URL, an assignment, an address, a path
    /// or a secret (long mixed letters and digits) are dropped; at most 80 characters.
    public static func clean(_ description: String) -> String? {
        let words = description.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).map(String.init).filter { word in
            if word.contains("://") || word.contains("=") || word.contains("@") || word.contains("/") || word.contains("\\") { return false }
            if word.hasPrefix("-") || word.hasPrefix("$") || word.hasPrefix("~") { return false }
            let digits = word.filter(\.isNumber).count, letters = word.filter(\.isLetter).count
            if word.count >= 16 && digits > 0 && letters > 0 { return false }
            if word.count >= 32 { return false }
            return true
        }
        var text = words.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ".:;, ").union(.whitespaces))
        guard text.count >= 3 else { return nil }
        if text.count > 80 { text = String(text.prefix(79)) + "\u{2026}" }
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// The note for a Bash call, or nil when it has no usable description.
    public static func note(command: String, description: String?, at: Double) -> CommandNote? {
        guard !command.isEmpty, let description, let text = clean(description) else { return nil }
        return CommandNote(key: key(command: command), text: text, at: at)
    }

    /// `notes` plus `new`, the same command's earlier note replaced, the oldest dropped past `keep`.
    public static func adding(_ new: CommandNote, to notes: [CommandNote]?) -> [CommandNote] {
        Array(((notes ?? []).filter { $0.key != new.key } + [new]).suffix(keep))
    }

    /// The note for a process's command text.
    public static func lookup(command: String, in notes: [CommandNote]?) -> String? {
        let k = key(command: command)
        return notes?.last { $0.key == k }?.text
    }

    // MARK: Known tools

    /// A plain line for a process nobody described, by what the tool is. Only the program, a subcommand
    /// word and a port number from a tunnel's own -L are read; no other argument is looked at. `folder` is the
    /// process's working folder name.
    public static func known(argv: [String], folder: String?) -> String? {
        guard let first = argv.first else { return nil }
        let program = (first as NSString).lastPathComponent
        let rest = Array(argv.dropFirst())
        let words = Set(argv.map { ($0 as NSString).lastPathComponent })
        let at = folder.map { " (\($0))" } ?? ""
        func has(_ names: String...) -> Bool { names.contains { words.contains($0) } }
        switch program {
        case "mongod": return "Local MongoDB"
        case "redis-server": return "Local Redis"
        case "postgres": return "Local Postgres"
        case "ngrok": return "ngrok tunnel"
        case "localstack": return "LocalStack"
        case "colima", "dockerd", "com.docker.backend", "com.docker.vmnetd", "Docker": return "Docker"
        case "docker": return "Docker command"
        case "ssh":
            if let i = rest.firstIndex(of: "-L"), i + 1 < rest.count, let port = rest[i + 1].split(separator: ":").first, Int(port) != nil {
                return "SSH tunnel on :\(port)"
            }
            return rest.contains("-L") ? "SSH tunnel" : "SSH connection"
        case "ai-notch-vpn", "ai-notch-vpnd": return "AI Notch VPN"
        case "eas": return "EAS command"
        case "metro": return "Metro bundler" + at
        case "vite": return "Vite dev server" + at
        case "next": return "Next.js server" + at
        case "tail": return rest.contains("-f") || rest.contains("-F") ? "Following a log" : nil
        case "watch": return "Repeating a command"
        case "caffeinate": return "Keeping the Mac awake"
        default: break
        }
        if has("expo") && (has("start") || has("run:ios") || has("run:android")) { return "Expo dev server" + at }
        if has("metro") || (has("react-native") && has("start")) { return "Metro bundler" + at }
        if program == "node" || program == "npx" || program == "npm" || program == "pnpm" || program == "yarn" || program == "bun" {
            if has("nest") && has("start") { return "Nest dev server" + at }
            if argv.contains(where: { $0.hasSuffix("dist/main") || $0.hasSuffix("dist/main.js") }) { return "Local Node server" + at }
            if has("vite") { return "Vite dev server" + at }
            if has("next") { return "Next.js server" + at }
            if has("eas") { return "EAS command" }
            if has("expo") { return "Expo command" + at }
            if has("tsc") && (rest.contains("--watch") || rest.contains("-w")) { return "TypeScript watch" + at }
            if has("jest") || has("vitest") { return "Test runner" + at }
        }
        if program.hasPrefix("python"), has("http.server") { return "Static file server" }
        return nil
    }
}

/// The same notes read from a Claude Code transcript: each assistant `tool_use` of the Bash tool carries its
/// command and a plain description. The app reads them itself, so they show even when the hook that ran is
/// an older copy (a root-owned snapshot of the hook, for one, is only refreshed by the deploy gate).
public enum TranscriptNotes {
    /// Notes for the Bash calls in `tail` (the last part of a transcript, JSON lines), newest last.
    public static func notes(inTail tail: String) -> [CommandNote] {
        var out: [CommandNote] = []
        for line in tail.split(separator: "\n") where line.contains("\"Bash\"") && line.contains("\"description\"") {
            guard let data = line.data(using: .utf8),
                  let entry = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let message = entry["message"] as? [String: Any],
                  let content = message["content"] as? [[String: Any]] else { continue }
            for item in content where item["type"] as? String == "tool_use" && item["name"] as? String == "Bash" {
                guard let input = item["input"] as? [String: Any], let command = input["command"] as? String else { continue }
                if let note = CommandPlain.note(command: command, description: input["description"] as? String, at: 0) { out = CommandPlain.adding(note, to: out) }
            }
        }
        return out
    }
}
