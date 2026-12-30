import Foundation

/// What a step is drawn as: reading, editing, running a command, or a step without a bar of its own (a plan, a message).
public enum AgentStepSort: String, Sendable, CaseIterable {
    case read, edit, run, other
}

/// The words of one step: a file's name, a plain noun, or the call's own cleaned description. Never the command line.
public struct AgentStepWords: Equatable, Sendable {
    public var sort: AgentStepSort
    /// "Reading rules.ts" while it runs, "Read rules.ts" once it is over.
    public var doing: String
    public var did: String
    /// A question or a plan put to you.
    public var isAsk = false

    init(_ sort: AgentStepSort, _ doing: String, _ did: String, isAsk: Bool = false) {
        self.sort = sort; self.doing = doing; self.did = did; self.isAsk = isAsk
    }

    public static func of(tool: String, input: [String: Any] = [:]) -> AgentStepWords {
        let file = AgentText.fileName((input["file_path"] ?? input["path"] ?? input["notebook_path"]) as? String)
        let note = AgentText.note(input["description"] as? String)
        func with(_ words: String) -> String { note.map { "\(words): \($0)" } ?? words }
        let step = DayWords.step(tool: tool, input: input)
        if tool.hasPrefix("mcp__") || tool.hasPrefix("MCP:") {
            let what = step.phrase.map { $0.replacingOccurrences(of: "Using ", with: "") } ?? "connected tools"
            let call = (tool.components(separatedBy: "__").last ?? "").lowercased()
            let reads = ["get", "list", "read", "search", "query", "fetch", "view", "find", "retrieve", "load", "describe"].contains { call.hasPrefix($0) || call.contains("_\($0)") }
            return .init(reads ? .read : .run, "Using \(what)", "Used \(what)")
        }
        switch tool {
        case "Bash", "Shell", "shell", "local_shell", "exec_command", "run_shell_command":
            switch step.kind {
            case .test: return .init(.run, "Running the tests", "Ran the tests")
            case .types: return .init(.run, "Running the type check", "Ran the type check")
            case .lint: return .init(.run, "Running the style check", "Ran the style check")
            case .build: return .init(.run, "Running a build", "Ran a build")
            case .install: return .init(.run, "Installing packages", "Installed packages")
            case .serve: return .init(.run, "Starting the app", "Started the app")
            case .commit: return .init(.run, "Committing", "Made a commit")
            case .push: return .init(.run, "Pushing the code", "Pushed the code")
            case .read: return .init(.read, with("Reading files"), with("Read files"))
            case .git: return .init(.run, with("Running git"), with("Ran git"))
            default: return .init(.run, with("Running a command"), with("Ran a command"))
            }
        case "Read", "NotebookRead", "read_file", "view_image": return .init(.read, "Reading \(file ?? "a file")", "Read \(file ?? "a file")")
        case "Grep", "Glob", "SemanticSearch", "search_file_content", "grep_search", "glob": return .init(.read, "Searching the code", "Searched the code")
        case "LS", "list_directory", "read_many_files", "ReadLints": return .init(.read, "Reading files", "Read files")
        case "WebSearch", "google_web_search", "web_search": return .init(.read, "Searching the web", "Searched the web")
        case "WebFetch", "web_fetch": return .init(.read, "Reading a web page", "Read a web page")
        case "Skill": return .init(.read, "Reading a guide", "Read a guide")
        case "TaskOutput", "BashOutput": return .init(.read, "Reading a command's output", "Read a command's output")
        case "Agent", "Task": return .init(.other, "Starting \(note ?? "a helper")", "Started \(note ?? "a helper")")
        case "SendMessage": return .init(.other, "Writing to another agent", "Wrote to another agent")
        case "AskUserQuestion", "AskQuestion": return .init(.other, "Asking you a question", "Asked you a question", isAsk: true)
        case "ExitPlanMode": return .init(.other, "Asking you to approve its plan", "Asked you to approve its plan", isAsk: true)
        case "Monitor": return .init(.run, with("Watching a command"), with("Watched a command"))
        default:
            if step.kind == .edit { return .init(.edit, "Editing \(file ?? "a file")", "Edited \(file ?? "a file")") }
            if step.kind == .plan { return .init(.other, "Planning", "Planned") }
            return .init(.other, "Working", "Worked")
        }
    }
}

extension AgentStepWords {
    /// What a question or a plan puts to you: its first question, and how many more.
    static func question(tool: String, input: [String: Any]) -> String? {
        if tool == "ExitPlanMode" { return "The plan is ready" }
        let all = (input["questions"] as? [[String: Any]] ?? []).compactMap { $0["question"] as? String }
        guard let first = all.first.flatMap({ AgentText.line($0) ?? AgentText.passage($0, limit: 90) }) else { return nil }
        return all.count > 1 ? "\(first) And \(all.count - 1) more" : first
    }

    /// What a permission prompt for a step asks, in the step's own plain words: "Run the tests?", "Change rules.ts?".
    public static func asking(tool: String, doing: String?) -> String {
        if let doing {
            // "Running a command: Count the open orders": the call's own description says it best.
            if let colon = doing.range(of: ": ") { return doing[colon.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: ".?! ")) + "?" }
            let verbs = ["Reading": "Read", "Editing": "Change", "Running": "Run", "Searching": "Search", "Installing": "Install", "Starting": "Start",
                         "Committing": "Make a commit", "Pushing": "Push", "Using": "Use", "Watching": "Watch"]
            let first = doing.prefix { $0 != " " }
            if doing == "Running a command" { return "Run this command?" }
            if let verb = verbs[String(first)] { return verb + doing.dropFirst(first.count) + "?" }
        }
        switch tool {
        case "Bash": return "Run a command?"
        case "Edit", "MultiEdit", "Write", "NotebookEdit": return "Change a file?"
        case "Read": return "Read a file?"
        case "": return "It asked you something"
        default: return tool.hasPrefix("mcp__") ? "Use a connected tool?" : "Use \(tool)?"
        }
    }
}

/// Text of a log made fit to show: one line, no command, address, link or anything that looks like a key.
public enum AgentText {
    /// A file's own name, or nil when the name itself could give something away or is only a long id.
    public static func fileName(_ path: String?) -> String? {
        guard let path, !path.isEmpty else { return nil }
        let name = (path as NSString).lastPathComponent
        guard name != "/", !name.contains("@"), !name.contains("="), !isJumble((name as NSString).deletingPathExtension) else { return nil }
        return name.count > 44 ? name.prefix(28) + "\u{2026}" + name.suffix(13) : name
    }

    /// A call's description, cleaned; nil when it speaks of a password, a key and the like.
    public static func note(_ text: String?) -> String? {
        guard let text, let clean = CommandPlain.clean(text) else { return nil }
        let words = clean.lowercased().split { !$0.isLetter }.map(String.init)
        return words.contains(where: DayWords.secretCues.contains) ? nil : clean
    }

    /// The first plain sentence of a message, at most `limit` characters. Headings, tables, code and marks are left out.
    public static func line(_ text: String?, limit: Int = 90) -> String? {
        guard let text else { return nil }
        var inFence = false, heading: String?
        for raw in text.prefix(20_000).split(whereSeparator: \.isNewline) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") { inFence.toggle(); continue }
            if inFence || line.hasPrefix("|") || line.hasPrefix("<") || line.hasPrefix("---") { continue }
            let isHeading = line.hasPrefix("#")
            line = plain(line)
            guard line.split(separator: " ").count >= 2 else { continue }
            if isHeading { heading = heading ?? line; continue }
            // "Here is what changed:" says nothing alone.
            if line.hasSuffix(":") { heading = heading ?? String(line.dropLast()); continue }
            return cut(sentence(line), limit)
        }
        return heading.map { cut($0, limit) }
    }

    /// Up to `limit` characters of a message as one run of text.
    public static func passage(_ text: String?, limit: Int = 320) -> String? {
        guard let text else { return nil }
        var inFence = false, out: [String] = [], length = 0
        for raw in text.prefix(20_000).split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") { inFence.toggle(); continue }
            if inFence || line.hasPrefix("|") || line.hasPrefix("---") || line.hasPrefix("<") { continue }
            let words = plain(line)
            if words.isEmpty { continue }
            out.append(words); length += words.count
            if length > limit { break }
        }
        return out.isEmpty ? nil : cut(out.joined(separator: " "), limit)
    }

    static func cut(_ text: String, _ limit: Int) -> String {
        guard text.count > limit else { return text }
        let head = text.prefix(limit - 1)
        let end = head.lastIndex(of: " ") ?? head.endIndex
        return head[..<end].trimmingCharacters(in: CharacterSet(charactersIn: " ,;:.-")) + "\u{2026}"
    }

    private static func sentence(_ line: String) -> String {
        var from = line.startIndex
        while let dot = line[from...].firstIndex(where: { ".!?".contains($0) }) {
            let next = line.index(after: dot)
            // "Reviewed 3 files." ends a sentence, "v1.2" and "rules.ts" do not, and neither does "1. ".
            if next == line.endIndex || line[next] == " ", line[..<dot].count > 11 { return String(line[..<dot]) }
            from = next
            if from == line.endIndex { break }
        }
        return line
    }

    /// Marks away; links, addresses, assignments and keys out; a path only by its file's name.
    static func plain(_ line: String) -> String {
        var text = line
        while let c = text.first, "#>*-+ \u{2022}".contains(c) { text.removeFirst() }
        // [words](link) keeps its words.
        text = text.replacingOccurrences(of: #"\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "").replacingOccurrences(of: "__", with: "")
        var out: [String] = [], isSecret = false
        for piece in text.split(whereSeparator: \.isWhitespace) {
            let word = String(piece), core = word.trimmingCharacters(in: .punctuationCharacters)
            defer { isSecret = DayWords.secretCues.contains(core.lowercased()) || (isSecret && ["is", "was", ":"].contains(core.lowercased())) }
            if isSecret, core.contains(where: \.isNumber) { continue }
            if word.contains("://") || word.contains("@") || word.contains("=") || word.hasPrefix("$") || word.hasPrefix("--") { continue }
            if word.contains("/"), !isPlainPair(core) {
                guard let name = fileName(core), name != core || core.hasPrefix("/") == false else { continue }
                out.append(name + (word.hasSuffix(",") ? "," : word.hasSuffix(".") ? "." : ""))
                continue
            }
            if isJumble(core) { continue }
            out.append(word)
        }
        return out.joined(separator: " ")
    }

    /// "and/or", "17/17": a slash between two short things, not a path.
    private static func isPlainPair(_ word: String) -> Bool {
        let bits = word.split(separator: "/", omittingEmptySubsequences: false)
        return bits.count == 2 && bits.allSatisfy { !$0.isEmpty && $0.count <= 12 && !$0.contains(".") && !$0.contains("~") }
    }

    /// A long run of letters and digits: an id, a hash or a key.
    static func isJumble(_ word: String) -> Bool {
        let digits = word.filter(\.isNumber).count, letters = word.filter(\.isLetter).count
        if word.count >= 40, !word.contains(" ") { return true }
        return word.count >= 16 && digits >= 3 && letters >= 3 && !word.contains(".")
    }
}
