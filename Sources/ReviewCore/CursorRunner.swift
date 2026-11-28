import Foundation

// Everything a Cursor review needs, generated inside the run's own scratch folder: a runner workspace
// (`<scratch>/cursor-runner`) with its `.cursor/cli.json` (the shell allow-list), `.cursor/hooks.json` and the guard
// script, and `.cursor/agents/` (the review's lens and verifier, converted from the Claude agent files at run time).
// The user's skill, agents, `~/.cursor` files and review rules are only read, never changed. No AppKit, no network.
//
// Measured with cursor-agent 2026.11 (a throwaway dummy repo): a shell allow-list refuses an unlisted command on the
// spot with no prompt, and `Shell(git:-C * log*)` matches `git -C <dir> log …`; `Write(...)` allow rules do not confine
// writes (the guard does); a project `cli.json` cannot set `approvalMode` (the schema rejects the key), so the global
// mode is read and anything but `allowlist` stops the review.

public enum CursorRunner {
    public static let folderName = "cursor-runner"
    public static let eventsFile = "cursor-events.jsonl"
    public static let streamFile = "cursor-stream.jsonl"
    /// Files of the app inside the scratch folder that the agent may not write.
    public static let protectedFiles = [eventsFile, streamFile, "cursor-stream.err", "out.json", "err.log", "reply-out.json", "reply-err.log",
                                        RunMarker.fileName(reply: false), RunMarker.fileName(reply: true)]

    public static func runner(scratch: String) -> String { scratch + "/" + folderName }

    // MARK: cli.json

    /// The shell allow-list: what `ReviewCommand.allowedTools` allows, in Cursor's rule syntax (`Shell(git:log*)`,
    /// `Shell(git:-C * log*)`), and nothing broader; reads inside the folders the run uses; absolute deny rules for
    /// writes to the repository, the runner and the user's own config. The guard script is the real write limit.
    public static func cliJSON(scratch: String, repo: String, skillDir: String, bbget: String, home: String) -> String {
        let gitRead = ["log", "diff", "show", "merge-base", "rev-parse", "status", "ls-files", "ls-tree", "cat-file", "grep",
                       "blame", "branch --show-current", "branch -r", "branch -a", "branch --list", "branch --contains", "remote get-url", "shortlog", "describe", "name-rev", "for-each-ref"]
        var allow: [String] = []
        for root in [scratch, repo, skillDir] { allow.append("Read(\(root)/**)") }
        allow.append("Write(\(scratch)/**)")
        for sub in gitRead { allow += ["Shell(git:\(sub)*)", "Shell(git:-C * \(sub)*)"] }
        allow += ["Shell(git:fetch*)", "Shell(git:-C * fetch*)", "Shell(git:worktree add*)", "Shell(git:-C * worktree add*)",
                  "Shell(git:worktree remove*)", "Shell(git:-C * worktree remove*)", "Shell(git:worktree list*)", "Shell(git:worktree prune*)",
                  "Shell(cd)", "Shell(\(bbget))", "Shell(bbget)", "Shell(mkdir)"]
        for tool in ["ls", "wc", "head", "tail", "cat", "rg", "grep", "jq", "sort", "uniq", "cut", "tr", "sed", "awk", "diff", "stat", "date", "pwd", "echo", "basename", "dirname"] {
            allow.append("Shell(\(tool))")
        }
        var deny = ["Read(**/.env)", "Read(**/.env.*)"]
        for dir in [repo, runner(scratch: scratch), home + "/.cursor", home + "/.claude", home + "/.ssh", home + "/Code"] where dir != scratch {
            deny.append("Write(\(dir)/**)")
        }
        // Not a Cursor rule on the wt checkout inside the scratch folder: the guard refuses writes there.
        for program in ["curl", "wget", "tee", "rm", "mv", "cp", "touch", "chmod", "python3", "node", "npm", "pnpm", "yarn", "sh", "bash", "zsh"] { deny.append("Shell(\(program))") }
        return json(["permissions": ["allow": allow, "deny": deny]])
    }

    // MARK: hooks.json and the guard's settings

    /// `command` is a shell line: both paths are quoted (the scratch folder is under "Application Support").
    public static func hooksJSON(node: String, guardPath: String) -> String {
        let command = shellQuote(node) + " " + shellQuote(guardPath)
        return json(["version": 1, "hooks": ["preToolUse": [["command": command, "timeout": 5, "failClosed": true]]]])
    }

    public static func guardConfig(scratch: String, bbget: String) -> String {
        json(["scratch": scratch, "runner": runner(scratch: scratch), "events": scratch + "/" + eventsFile, "bbget": bbget, "protected": protectedFiles])
    }

    public static func shellQuote(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    static func json(_ object: Any) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    // MARK: Agents

    /// A Claude agent file as a Cursor agent file: the name and description kept (the description in quotes, as it holds
    /// colons), `model` set to the pick, `readonly: false` (a read-only agent loses all shell), Claude-only keys (`tools`,
    /// `effort`) dropped, and the one tool name that differs in the body (Bash is Shell) mapped. The original is not touched.
    public static func convertAgent(_ file: String, model: String) -> (name: String, text: String)? {
        let (meta, body) = ReviewAgents.parts(of: file)
        guard let name = meta["name"], !name.isEmpty, !body.isEmpty, name.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil else { return nil }
        let description = meta["description"] ?? name
        let mapped = body.replacingOccurrences(of: "\\bBash\\b", with: "Shell", options: .regularExpression)
        let text = """
        ---
        name: \(name)
        description: \(jsonString(description))
        model: \(model)
        readonly: false
        ---
        \(mapped)

        """
        return (name, text)
    }

    static func jsonString(_ text: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [text], options: [.withoutEscapingSlashes])) ?? Data("[\"\"]".utf8)
        let array = String(decoding: data, as: UTF8.self)
        return String(array.dropFirst().dropLast())
    }

    // MARK: Writing the runner

    public struct Plan: Sendable {
        public var scratch: String
        public var repo: String
        public var skillDir: String
        public var home: String
        public var node: String
        public var bbget: String
        public var model: String
        public var agentFiles: [String]

        public init(scratch: String, repo: String, skillDir: String, home: String, node: String, bbget: String, model: String, agentFiles: [String]) {
            self.scratch = scratch; self.repo = repo; self.skillDir = skillDir; self.home = home; self.node = node; self.bbget = bbget; self.model = model; self.agentFiles = agentFiles
        }
    }

    /// The runner folder, made new each run. False when any file cannot be written.
    @discardableResult
    public static func write(_ plan: Plan) -> Bool {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: runner(scratch: plan.scratch), isDirectory: true)
        try? fm.removeItem(at: root)
        let cursor = root.appendingPathComponent(".cursor", isDirectory: true)
        let hooks = cursor.appendingPathComponent("hooks", isDirectory: true)
        let agents = cursor.appendingPathComponent("agents", isDirectory: true)
        do {
            try fm.createDirectory(at: hooks, withIntermediateDirectories: true)
            try fm.createDirectory(at: agents, withIntermediateDirectories: true)
            let guardURL = hooks.appendingPathComponent("guard.mjs")
            try guardSource().write(to: guardURL, atomically: true, encoding: .utf8)
            try guardConfig(scratch: plan.scratch, bbget: plan.bbget).write(to: hooks.appendingPathComponent("guard-config.json"), atomically: true, encoding: .utf8)
            try hooksJSON(node: plan.node, guardPath: guardURL.path).write(to: cursor.appendingPathComponent("hooks.json"), atomically: true, encoding: .utf8)
            try cliJSON(scratch: plan.scratch, repo: plan.repo, skillDir: plan.skillDir, bbget: plan.bbget, home: plan.home)
                .write(to: cursor.appendingPathComponent("cli.json"), atomically: true, encoding: .utf8)
            for file in plan.agentFiles {
                guard let agent = convertAgent(file, model: plan.model) else { continue }
                try agent.text.write(to: agents.appendingPathComponent(agent.name + ".md"), atomically: true, encoding: .utf8)
            }
            // The events file exists from the start: the lanes read it from its first line.
            if !fm.fileExists(atPath: plan.scratch + "/" + eventsFile) { fm.createFile(atPath: plan.scratch + "/" + eventsFile, contents: nil) }
            return true
        } catch { return false }
    }

    /// The guard source without the indentation the raw string carries in this file.
    public static func guardSource() -> String { CursorGuard.source }

    // MARK: The command

    /// A short engine note in the prompt only: the skill is the same text on both engines.
    public static let engineNote = "ENGINE: this is the Cursor agent, not Claude Code. Dispatch each subagent with the Task tool: wherever the skill says `subagent_type: \"<name>\"` (or the Agent tool), call Task with that name as `subagent_type` and the same prompt. The shell tool is Shell (the skill's Bash); Read, Grep, Glob and Write keep their names. A call the review guard refuses says so: do not try to get around it."

    public static func prompt(prNumber: Int, scratch: String, skill: String, bbget: String, branch: BranchTarget? = nil, extra: [String] = []) -> String {
        ReviewCommand.prompt(prNumber: prNumber, scratch: scratch, skill: skill, bbget: bbget, branch: branch, extra: extra + [engineNote])
    }

    /// `cursor-agent -p --model <id> --workspace <runner> --add-dir … --output-format stream-json --trust <prompt>`: no
    /// `--force`, no `--yolo`. The prompt goes last, after `--`.
    public static func arguments(model: String, scratch: String, repo: String, skillDir: String, prompt: String) -> [String] {
        ["-p", "--model", model, "--workspace", runner(scratch: scratch),
         "--add-dir", repo, "--add-dir", scratch, "--add-dir", skillDir,
         "--output-format", "stream-json", "--trust", "--", prompt]
    }

    /// The child's environment: the notch's own (no Cursor API key: the run uses the login), a PATH that finds git, node
    /// and jq, the read token and the review folder (for the Bitbucket helper), `NO_COLOR`.
    public static func environment(base: [String: String]) -> [String: String] {
        var env = base
        env["CURSOR_API_KEY"] = nil
        env["NO_COLOR"] = "1"
        return env
    }

    // MARK: The global approval mode

    /// Cursor's global `approvalMode`, read from `~/.cursor/cli-config.json` (only that key is looked at). A review runs only
    /// on `allowlist`: with `unrestricted` or `auto-review` the shell allow-list would not hold.
    public enum Approval: Equatable, Sendable {
        case allowlist
        case unsafe(String)
        case unknown

        public var refusal: String? {
            if case .unsafe(let mode) = self {
                return "Cursor's approval mode is \"\(mode)\", not \"allowlist\": a review would not be confined to read-only commands. Set it to Allowlist in Cursor (cursor-agent, /settings) and try again."
            }
            return nil
        }
    }

    public static func approval(configData: Data?) -> Approval {
        guard let configData, let object = (try? JSONSerialization.jsonObject(with: configData)) as? [String: Any] else { return .unknown }
        // A missing key is Cursor's default.
        let mode = object["approvalMode"] as? String ?? "allowlist"
        return mode == "allowlist" ? .allowlist : .unsafe(mode)
    }

    public static func globalConfigURL(home: String = NSHomeDirectory()) -> URL { URL(fileURLWithPath: home + "/.cursor/cli-config.json") }
}
