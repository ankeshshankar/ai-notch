import Foundation

// "Send failure to an agent", without the UI: the text a new agent gets, whether a folder is fit for it, the separate copy
// that keeps it away from unsaved work, and the small script that starts it. Nothing here runs anything.

/// What failed, and the text made of it. Only what the page shows goes in: the step, the failing tests, the error lines.
public struct FailureBrief: Equatable, Sendable {
    public struct Step: Equatable, Sendable {
        public var name: String, tests: [String], more: Int, lines: [String]
        /// Said over the lines when they are the log's end and not an error.
        public var over: String?
        public init(name: String, tests: [String] = [], more: Int = 0, lines: [String] = [], over: String? = nil) {
            self.name = name; self.tests = tests; self.more = more; self.lines = lines; self.over = over
        }
    }
    public var title: String, commit: String?, steps: [Step]
    public init(title: String, commit: String?, steps: [Step]) { self.title = title; self.commit = commit; self.steps = steps }

    static let mostLines = 12, longest = 300

    /// `mask` hides what looks like a secret: every part goes through it, and then the whole text.
    public func text(mask: (String) -> String) -> String {
        let named = steps.map { Step(name: Self.line($0.name, mask), tests: $0.tests.map { Self.line($0, mask) }.filter { !$0.isEmpty }, more: max(0, $0.more), lines: Self.block($0.lines, mask), over: $0.over) }
        let at = named.isEmpty ? "" : " at " + Self.list(named.map(\.name))
        // The short commit is a plain number, never a secret: it goes in after the last mask.
        let mark = "\u{1}", hash = commit.flatMap { Self.isCommit($0) ? String($0.prefix(7)) : nil }
        var parts = ["The pipeline for \u{201C}\(Self.line(title, mask))\u{201D} failed\(at)\(hash == nil ? "" : ", on commit \(mark)")."]
        parts += named.map { Self.say($0, alone: named.count == 1) }.filter { !$0.isEmpty }
        parts.append("Find the cause, fix it, and \(Self.again(named)).\n\(Self.ending)")
        return mask(parts.joined(separator: "\n\n")).replacingOccurrences(of: mark, with: hash ?? "")
    }

    public static let ending = "Do not push or merge. Tell me what you changed."

    private static func say(_ s: Step, alone: Bool) -> String {
        var out: [String] = []
        if !s.tests.isEmpty {
            out.append(alone ? "Failing tests:" : "\(s.name), failing tests:")
            out += s.tests.enumerated().map { "\($0.offset + 1). \($0.element)" }
            if s.more > 0 { out.append("and \(s.more) more") }
        } else if let over = s.over { out.append(alone ? over : "\(s.name). \(over)") }
        else if !s.lines.isEmpty { out.append(alone ? "The error:" : "\(s.name):") }
        return (out + s.lines).joined(separator: "\n")
    }

    private static func again(_ steps: [Step]) -> String {
        let count = steps.reduce(0) { $0 + $1.tests.count + $1.more }
        if steps.isEmpty { return "run what failed again" }
        if steps.allSatisfy({ !$0.tests.isEmpty }) {
            let words = ["two", "three", "four", "five", "six"]
            return count == 1 ? "run this test again" : steps.contains { $0.more > 0 } || count > 6 ? "run the failing tests again" : "run these \(words[count - 2]) tests again"
        }
        return "run \(list(steps.map(\.name))) again"
    }

    private static func list(_ names: [String]) -> String {
        names.count < 2 ? names.first ?? "" : names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }
    /// One line, without control characters.
    private static func line(_ text: String, _ mask: (String) -> String) -> String {
        String(plain(mask(text)).split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(longest))
    }
    /// The lines are masked together first: a key can run over several.
    private static func block(_ lines: [String], _ mask: (String) -> String) -> [String] {
        mask(lines.prefix(mostLines).joined(separator: "\n")).components(separatedBy: "\n").map { String(plain($0).prefix(longest)) }.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }
    static func plain(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { $0 == "\n" || $0 == "\t" || !CharacterSet.controlCharacters.contains($0) }))
    }
    public static func isCommit(_ text: String) -> Bool { (7...64).contains(text.count) && text.allSatisfy { $0.isASCII && $0.isHexDigit } }
}

/// What git says of one folder, for one pull request.
public struct AgentFolder: Equatable, Sendable {
    public var path: String
    public var exists = true
    /// It is a checkout of the pull request's repository.
    public var isRepository = true
    /// Nil: no branch is checked out.
    public var branch: String?
    public var unsaved = 0
    /// What it has checked out holds the commit that failed.
    public var hasCommit = true
    public init(path: String, exists: Bool = true, isRepository: Bool = true, branch: String? = nil, unsaved: Int = 0, hasCommit: Bool = true) {
        self.path = path; self.exists = exists; self.isRepository = isRepository; self.branch = branch; self.unsaved = unsaved; self.hasCommit = hasCommit
    }

    public enum Fit: Equatable, Sendable { case ready, missing, otherRepository, otherBranch, unsaved(Int), older }

    public func fit(for branch: String) -> Fit {
        if !exists { return .missing }
        if !isRepository { return .otherRepository }
        if self.branch != branch { return .otherBranch }
        if unsaved > 0 { return .unsaved(unsaved) }
        return hasCommit ? .ready : .older
    }
}

/// A checkout beside the folder, for the agent alone. It is planned here and made only when the agent is started.
public struct AgentCopy: Hashable, Sendable {
    /// The pull request's branch in this clone.
    public enum Branch: Equatable, Sendable {
        case none
        /// No folder has it open.
        case free(hasCommit: Bool)
        case open
    }
    public var path: String, branch: String, isNewBranch: Bool, arguments: [String]
    public init(path: String, branch: String, isNewBranch: Bool, arguments: [String]) { self.path = path; self.branch = branch; self.isNewBranch = isNewBranch; self.arguments = arguments }

    /// Nil: a name or a commit git could read as something else.
    public static func plan(main: String, branch: String, commit: String, state: Branch, isTaken: (String) -> Bool, hasBranch: (String) -> Bool) -> AgentCopy? {
        guard FailureBrief.isCommit(commit), isBranch(branch) else { return nil }
        let base = (main as NSString).deletingLastPathComponent + "/" + (main as NSString).lastPathComponent + "-" + slug(branch)
        guard let path = first(base, free: { !isTaken($0) }) else { return nil }
        // Hooks of the repository stay out of it: the copy is only a checkout.
        let add = ["-c", "core.hooksPath=/dev/null", "worktree", "add"]
        switch state {
        case .free(true): return .init(path: path, branch: branch, isNewBranch: false, arguments: add + [path, branch])
        case .none: return .init(path: path, branch: branch, isNewBranch: false, arguments: add + ["--no-track", "-b", branch, path, commit])
        case .free(false), .open:
            // The branch is open elsewhere, or older here: it is never moved. The copy gets one of its own.
            guard let own = first(branch + "-agent", free: { !hasBranch($0) }) else { return nil }
            return .init(path: path, branch: own, isNewBranch: true, arguments: add + ["--no-track", "-b", own, path, commit])
        }
    }

    private static func first(_ name: String, free: (String) -> Bool) -> String? {
        free(name) ? name : (2...50).lazy.map { "\(name)-\($0)" }.first(where: free)
    }
    static func slug(_ branch: String) -> String {
        let words = branch.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        return String(words.joined(separator: "-").lowercased().prefix(60))
    }
    /// The names git allows, and none that reads as an option.
    static func isBranch(_ name: String) -> Bool {
        !name.isEmpty && name.count < 200 && !name.hasPrefix("-") && !name.hasPrefix("/") && !name.hasSuffix("/") && !name.hasSuffix(".lock") && !name.contains("..") && !name.contains("@{")
            && !name.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) || CharacterSet.whitespaces.contains($0) || "~^:?*[\\".unicodeScalars.contains($0) }
    }
}

/// Starts one agent in a terminal window: a normal chat with its first message, asking for permission as every chat does.
public struct AgentScript: Equatable, Sendable {
    /// The private folder of this start; it holds the text, and what the script says back.
    public var home: String
    public var folder: String, claude: String, model: String, session: String
    public init(home: String, folder: String, claude: String, model: String, session: String) { self.home = home; self.folder = folder; self.claude = claude; self.model = model; self.session = session }

    public static let text = "text.txt", started = "started", ended = "ended", taken = "taken", file = "Fix the pipeline.command"

    public var script: String {
        """
        #!/bin/sh
        # Started by AI Notch: a new Claude Code chat about a failed pipeline. The text is in text.txt beside this file.
        here=\(Self.quote(home))
        # Only once: whoever makes this folder first has the start, this file or the app that gave up waiting for it.
        mkdir "$here/\(Self.taken)" 2>/dev/null || exit 1
        cd \(Self.quote(folder)) || { echo folder > "$here/\(Self.ended)"; exit 1; }
        echo $$ > "$here/\(Self.started)"
        \(Self.quote(claude)) --model \(Self.quote(model)) --session-id \(Self.quote(session)) "$(cat "$here/\(Self.text)")"
        echo $? > "$here/\(Self.ended)"

        """
    }

    /// The text as it is handed over: never empty, never something that reads as an option.
    public static func message(_ text: String) -> String? {
        let text = FailureBrief.plain(text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= 60_000 else { return nil }
        return ["-", "/", "!", "#"].contains { text.hasPrefix($0) } ? "About a failed pipeline:\n" + text : text
    }

    static func quote(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}
