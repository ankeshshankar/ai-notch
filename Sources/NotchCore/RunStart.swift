import Foundation

/// Who started a chat. It is the user's own unless a fact says that a program did: another chat's shell, or a script.
/// What cannot be known stays the user's own (`nil`), so a real chat is never folded away.
public enum Starter: String, Codable, Sendable {
    case person, chat, script

    /// In the words a chat's file and the day's log keep it in. A word of a later version is nothing known.
    public static func isAutomatic(_ word: String?) -> Bool { word == chat.rawValue || word == script.rawValue }
}

/// One process, as much as telling who started a chat needs.
public struct RunProcess: Equatable, Sendable {
    public var pid: Int32, parent: Int32
    /// Its process group. A command typed at a prompt leads one of its own; what a script runs stays in the script's.
    public var group: Int32
    /// Seconds since 1970: with the pid, what makes it this process and not a later one with its number.
    public var start: Double
    public var hasTerminal: Bool
    /// The executable's path.
    public var path: String
    /// A shell someone types into, or its copy of itself for "( … )" or "$( … )": not a script.
    public var isPrompt: Bool

    public init(pid: Int32, parent: Int32, group: Int32? = nil, start: Double = 0, hasTerminal: Bool = false, path: String, isPrompt: Bool = false) {
        self.pid = pid; self.parent = parent; self.group = group ?? pid; self.start = start
        self.hasTerminal = hasTerminal; self.path = path; self.isPrompt = isPrompt
    }

    /// Part of a Mac app (an editor's own agent, a terminal window).
    var isApp: Bool { path.contains(".app/Contents/") && !isScripting && RunStart.program(path) == nil }
    /// Cursor itself: a chat in it is a tab, not a process of its own.
    public var isCursorApp: Bool { path.split(separator: "/").contains { $0.hasPrefix("Cursor") && $0.hasSuffix(".app") } }
    var isNode: Bool { (path as NSString).lastPathComponent == "node" }
    /// A shell, or what runs scripts.
    var isScripting: Bool { Self.scripting.contains(name.lowercased()) || isPython || ["ruby", "perl"].contains(where: isVersion) }
    private static let shells: Set<String> = ["sh", "bash", "zsh", "dash", "fish", "ksh", "tcsh", "csh"]
    private static let scripting: Set<String> = shells.union(["env", "node", "bun", "deno", "make", "gmake", "just", "xargs", "timeout", "gtimeout", "nohup", "cron", "atrun", "launchd", "expect"])
    public var isShell: Bool { Self.shells.contains(name) }
    public var isPython: Bool { isVersion(of: "python") }
    private var name: String { (path as NSString).lastPathComponent }
    /// "python3.13" of "python".
    private func isVersion(of program: String) -> Bool {
        let name = name.lowercased()
        return name.hasPrefix(program) && name.dropFirst(program.count).allSatisfy { $0.isNumber || $0 == "." }
    }

    /// Whether a shell with these arguments, itself first, reads what someone types: no command and no script's name among them.
    public static func isPrompt(_ arguments: [String]) -> Bool {
        var shell = arguments.first.map { ($0 as NSString).lastPathComponent.drop { $0 == "-" } } ?? "", words = arguments.dropFirst()
        // xonsh is a Python script: "python3 /x/bin/xonsh -i", "python3 -m xonsh". Any other script is none to type into.
        if shell.lowercased().hasPrefix("python") {
            words = words.drop { $0.hasPrefix("-") }
            guard words.popFirst().map({ ($0 as NSString).lastPathComponent }) == "xonsh" else { return false }
            shell = "xonsh"
        }
        let own = valued[String(shell)], valued = own ?? ("oO", ["rcfile", "init-file"])
        while let word = words.popFirst() {
            guard word.hasPrefix("-") || word.hasPrefix("+") else { return false }
            if word == "--" { return words.isEmpty }
            let option = String(word.drop { $0 == "-" })
            if valued.words.contains(option) {
                _ = words.popFirst()
                // xonsh takes as many files there as are named.
                if option == "rc" { words = words.drop { !$0.hasPrefix("-") } }
            } else if word.hasPrefix("--") {
                if option.prefix(while: { $0 != "=" }) == "command" { return false }
            } else if !flags.contains(option) {
                var letters = word.dropFirst()
                while let letter = letters.popFirst() {
                    if letter == "c" { return false }
                    guard valued.letters.contains(letter) else { continue }
                    // Its value is the rest of this word, if there is any; for bash and its like always the next word.
                    if own != nil, !letters.isEmpty { break }
                    _ = words.popFirst()
                }
            }
        }
        return true
    }
    /// The options that take a value, as letters and as words. A shell that is not here is bash, or has its "-o" alone.
    private static let valued: [String: (letters: String, words: Set<String>)] = [
        "zsh": ("o", ["emulate"]),
        "fish": ("CdDfop", ["init-command", "debug", "debug-stack-frames", "features", "debug-output", "profile", "profile-startup"]),
        "xonsh": ("D", ["rc", "st", "shell-type"]),
    ]
    /// bash takes its words with one dash too: those with no value that hold a "c" or an "o".
    private static let flags: Set<String> = ["norc", "noprofile", "noediting", "protected", "restricted", "login", "posix", "verbose", "version"]
}

/// What the processes above a chat's own say about its start.
public enum RunStart {
    /// The agents' command-line programs.
    public enum Program: String, Sendable { case claude, cursor, codex, gemini }

    public struct Origin: Equatable, Sendable {
        public var starter: Starter?
        /// The chat that started it, when its environment names it.
        public var parent: String?
        /// The process of the agent that started it, to find its chat by.
        public var caller: Int32?
        public init(starter: Starter? = nil, parent: String? = nil, caller: Int32? = nil) { self.starter = starter; self.parent = parent; self.caller = caller }
    }

    /// Which agent's command line an executable is, by its file name or the folder its versions are kept in. An app called
    /// "Claude" or "Codex" is none: a command typed in an app's own terminal is the user's. Claude Code from npm is "claude.exe",
    /// on a Mac too.
    public static func program(_ path: String) -> Program? {
        let parts = path.split(separator: "/").map(String.init)
        guard let name = parts.last else { return nil }
        if name == "claude" || name == "claude.exe" || zip(parts, parts.dropFirst()).contains(where: { $0 == "claude" && $1 == "versions" }) { return .claude }
        if name == "cursor-agent" || parts.contains("cursor-agent") && !path.contains(".app/Contents/") { return .cursor }
        // By itself or with the machine it is for; "codex-code-mode-host" and the like work for the Codex above them.
        if name == "codex" || ["codex-aarch64", "codex-arm64", "codex-x86_64", "codex-exec", "codex-tui"].contains(where: name.hasPrefix) { return .codex }
        if name == "gemini" { return .gemini }
        return nil
    }

    /// The chain of processes from `pid` upwards, itself first.
    public static func chain(from pid: Int32, hops: Int = 24, read: (Int32) -> RunProcess?) -> [RunProcess] {
        var out: [RunProcess] = [], next = pid
        while next > 1, out.count < hops, let process = read(next), !out.contains(where: { $0.pid == process.pid }) {
            out.append(process)
            next = process.parent
        }
        return out
    }

    /// The agent's own process in a hook's chain: the nearest one, when it is of `program`. Cursor's command line may run its
    /// work in a child of its own: then the topmost of them in a row; a chat in the Cursor app has no process of its own.
    /// Gemini CLI runs under node: the first that is no shell.
    public static func own(_ program: Program, in chain: [RunProcess]) -> Int? {
        let isHost = { (p: RunProcess) in !p.isShell && (p.path as NSString).lastPathComponent != "env" }
        if program == .gemini { return chain.firstIndex(where: isHost) }
        guard var at = chain.firstIndex(where: { Self.program($0.path) != nil }), Self.program(chain[at].path) == program else {
            // One by another name: the first that names itself so, unless another agent's program comes before it.
            guard program != .cursor, let at = chain.firstIndex(where: { $0.path.lowercased().contains(program.rawValue) }) ?? (program == .codex ? chain.firstIndex(where: isHost) : nil),
                  !chain[...at].contains(where: { Self.program($0.path) != nil }) else { return nil }
            return at
        }
        guard program == .cursor else { return at }
        while at + 1 < chain.count, Self.program(chain[at + 1].path) == program { at += 1 }
        return at + 1 < chain.count && chain[at + 1].isCursorApp ? nil : at
    }

    /// Who started the `program` at `chain[own]`, from all it says of itself. `arguments`: its own, looked at for a few flags.
    /// `entrypoint`: how Claude Code says it was started. `thread`: the first line of a Codex thread's file, when it is there.
    public static func origin(of program: Program, chain: [RunProcess], own: Int, chat id: String, environment: [String: String],
                              arguments: [String], entrypoint: String? = nil, thread: Data? = nil) -> Origin {
        let words = arguments.dropFirst(), isServed = program == .codex && words.contains("app-server")
        if program == .codex, let thread, let helper = CodexThread.origin(thread) { return helper }
        let factory = AgentFactory.place(above: own, in: chain)
        // Codex keeps a thread's word for good, whoever goes on with it: in an editor or in Codex's own app, the user does.
        if isServed, thread != nil, factory == nil, isBelowApp(own, in: chain) { return Origin(starter: .person) }
        // What its starter says itself stands over all that is found out. One service of Codex may run chats of both kinds: each
        // thread has its own word there, and a thread not written down yet may still bring one.
        if let said = isServed ? thread.flatMap({ CodexThread.said($0, chat: id) }) : said(environment[word], above: own, in: chain, chat: id) { return said }
        if isServed {
            if factory != nil, thread == nil { return Origin() }
            if factory == .installed { return Origin(starter: .person) }
            return origin(served: own, in: chain, chat: id, environment: environment, thread: thread)
        }
        if factory == .installed { return Origin(starter: .person) }
        if factory == .built {
            let found = origin(chain: chain, own: own, chat: id, environment: environment, isPrint: false)
            return found.starter == .chat ? found : Origin(starter: .script)
        }
        switch program {
        case .claude:
            guard chain.indices.contains(own) else { return Origin() }
            let isSDK = entrypoint?.hasPrefix("sdk") == true, above = chain[(own + 1)...]
            let isBelowAgent = above.contains { RunStart.program($0.path) != nil }
            // A chat to type in is never a run: one below another Claude is kept in the background by it, and who opened that
            // one is not known. An SDK's run there may hold the entrypoint of the chat whose shell it is from, but its input
            // gives it away; an editor talks to the chat in its window the same way.
            let isFed = isFed(arguments)
            guard isSDK || isPrint(.claude, arguments: arguments) || isBelowAgent && isFed else {
                // Outside an app, a program that feeds it may be a script with the entrypoint of a chat's shell: not known.
                let isYours = isFed ? above.contains(where: \.isApp) : chain[own].hasTerminal || isHosted(above)
                return Origin(starter: !isBelowAgent && isYours ? .person : nil)
            }
            if !isSDK, above.first?.isApp == true { return Origin(starter: .person) }
            var out = origin(chain: chain, own: own, chat: id, environment: environment, isPrint: true)
            // Claude Code's own word that a program runs it stands, also for one typed at a prompt.
            if isSDK, out.starter == .person { out.starter = nil }
            return out
        case .codex, .cursor, .gemini: break
        }
        return origin(chain: chain, own: own, chat: id, environment: environment, isPrint: isPrint(program, arguments: arguments))
    }

    /// The variable in which a program says who started the agent that it runs: "<its own pid>:person", "<its own pid>:script"
    /// or "<its own pid>:chat:<the chat above, by the notch's id>".
    public static let word = "AI_NOTCH_STARTED_BY"

    /// What the variable says of the agent at `chain[own]`. All that the agent runs inherits it, so it counts only when the
    /// program it names is above the agent with no other agent between. A shell someone types into is no such program: the
    /// number is another process's now.
    static func said(_ value: String?, above own: Int, in chain: [RunProcess], chat id: String) -> Origin? {
        guard let value, let colon = value.firstIndex(of: ":"), let pid = Int32(value[..<colon]), chain.indices.contains(own) else { return nil }
        let between = chain[(own + 1)...].prefix { $0.pid != pid }
        guard let named = chain.dropFirst(own + 1 + between.count).first, !named.isPrompt, !between.contains(where: { program($0.path) != nil }) else { return nil }
        return said(value[value.index(after: colon)...], chat: id)
    }

    /// "person", "script" or "chat:<the chat above>". Any other word says nothing, so it hides no chat.
    static func said(_ word: Substring, chat id: String) -> Origin? {
        switch word {
        case "person": return Origin(starter: .person)
        case "script": return Origin(starter: .script)
        default:
            guard word.hasPrefix("chat:"), let parent = ParentLinks.explicit(String(word.dropFirst(5)), own: id) else { return nil }
            return Origin(starter: .chat, parent: parent)
        }
    }

    /// Who started a chat that Codex's service runs (`codex app-server`). One may serve many chats, long after the shell that
    /// first needed it is gone: what it holds from there says nothing of them. A program that started the service for itself
    /// is followed up to the chat whose shell ran it; else the name that the service's user gave counts.
    private static func origin(served own: Int, in chain: [RunProcess], chat id: String, environment: [String: String], thread: Data?) -> Origin {
        let above = clients(own, in: chain)
        if let client = above.first, !client.isShell, program(client.path) != .codex, let caller = above.first(where: { program($0.path) != nil }) {
            return Origin(starter: .chat, parent: chat(program(caller.path)!, environment, own: id), caller: caller.pid)
        }
        return Origin(starter: thread.flatMap(CodexThread.starter))
    }

    /// What is above an agent that a program runs for itself, that program first: npm's node script is one with the agent.
    static func clients(_ own: Int, in chain: [RunProcess]) -> ArraySlice<RunProcess> {
        let above = chain.dropFirst(own + 1)
        return above.first?.isNode == true ? above.dropFirst() : above
    }

    /// An app runs this agent for itself, and no other agent runs that app.
    private static func isBelowApp(_ own: Int, in chain: [RunProcess]) -> Bool {
        let above = clients(own, in: chain)
        return above.first?.isApp == true && !above.contains { program($0.path) != nil }
    }

    /// The processes reach an app, a login or a terminal keeper: whoever sits there is the user.
    private static func isHosted(_ above: some Sequence<RunProcess>) -> Bool { above.contains(where: isSeat) }
    private static func isSeat(_ p: RunProcess) -> Bool { p.isApp || hosts.contains((p.path as NSString).lastPathComponent) }

    /// Who started the agent at `chain[own]`. `environment`: the hook's, inherited from the agent's. `isPrint`: it answers
    /// one prompt and ends (`cursor-agent -p`, `codex exec`), so nobody sits at it. `chat`: the started chat's own id, which
    /// the environment may hold too.
    public static func origin(chain: [RunProcess], own: Int, chat id: String, environment: [String: String], isPrint: Bool) -> Origin {
        guard chain.indices.contains(own) else { return Origin() }
        // Codex from npm is a node script that runs the program as its child: the two are one.
        let isWrapped = program(chain[own].path) == .codex && own + 1 < chain.count && chain[own + 1].isNode
        let agent = chain[own + (isWrapped ? 1 : 0)], above = Array(chain[(own + (isWrapped ? 2 : 1))...])
        // Another agent's process is above it: that chat's shell ran it.
        if let at = above.firstIndex(where: { program($0.path) != nil }) {
            let caller = above[at], kind = program(caller.path)!
            return Origin(starter: .chat, parent: chat(kind, environment, own: id), caller: caller.pid)
        }
        // The chain reaches an app, a login or a terminal keeper: whoever sits there is the user. Else its starter is gone,
        // and what it left in the environment says whose shell it was.
        let isHosted = isHosted(above)
        for kind in callers(above, isHosted: isHosted, isPrint: isPrint) {
            if let parent = chat(kind, environment, own: id) { return Origin(starter: .chat, parent: parent) }
        }
        guard isPrint else { return Origin(starter: isHosted ? .person : nil) }
        // One prompt and no more: typed in a shell it is the user's, run by a script it is the script's.
        let leads = agent.group == agent.pid, isScript = { (p: RunProcess) in p.isScripting && !p.isPrompt }
        // No terminal and no app: a schedule or a service started it, or a script that is gone.
        if !agent.hasTerminal, !isHosted, leads || above.isEmpty { return Origin(starter: above.allSatisfy(\.isScripting) ? .script : nil) }
        // A prompt gives each command a group of its own, and a script may do so too: what is straight above it tells which.
        if leads, above.first.map({ !isScript($0) }) ?? true { return Origin(starter: .person) }
        // What runs it is one group. Anything there that is no script, or a shell someone types into: not known.
        let script = above.prefix { $0.group == above[0].group }
        return Origin(starter: !script.isEmpty && script.allSatisfy(isScript) ? .script : nil)
    }

    /// The agents whose mark in the environment says out of whose shell a run is. An app or tmux may have been opened from a
    /// chat's shell and holds the mark ever since, for all that you do there too: it says nothing of what you type. A run that
    /// nobody typed is another matter: in tmux it is that chat's, and in the Cursor app that of the chat there which ran it.
    private static func callers(_ above: [RunProcess], isHosted: Bool, isPrint: Bool) -> [Program] {
        guard isHosted else { return [.cursor, .codex, .claude] }
        // Typed there: a prompt is among the processes below the app or tmux, or its first one is a shell not known here.
        let below = above.prefix { !isSeat($0) }
        guard isPrint, !below.contains(where: \.isPrompt), below.last?.isScripting ?? true else { return [] }
        if above.contains(where: \.isCursorApp) { return [.cursor] }
        return above.contains { $0.isApp || $0.isPrompt } ? [] : [.cursor, .codex, .claude]
    }
    private static let hosts: Set<String> = ["login", "tmux", "screen", "zellij", "sshd", "sshd-session", "mosh-server"]

    /// The chat whose shell this is, as each agent tells the commands it runs.
    static func chat(_ program: Program, _ environment: [String: String], own: String) -> String? {
        let (key, prefix) = switch program {
        case .claude: ("CLAUDE_CODE_SESSION_ID", "")
        case .cursor: ("CURSOR_CONVERSATION_ID", "cursor-")
        case .codex: ("CODEX_THREAD_ID", "codex-")
        case .gemini: ("GEMINI_SESSION_ID", "gemini-")
        }
        return ParentLinks.explicit(environment[key], own: "").flatMap { prefix + $0 == own ? nil : prefix + $0 }
    }

    /// The chat that runs in process `pid`, of these. A file another agent's event left with its caller's process is none.
    public static func chat(running pid: Int32, in chats: [SessionState], own: String) -> String? {
        chats.filter { $0.pid == pid && $0.id != own && $0.entrypoint != nil }.max { $0.updatedAt < $1.updatedAt }?.id
    }

    /// Whether these arguments ask for one answer and no conversation.
    public static func isPrint(_ program: Program, arguments: [String]) -> Bool {
        let words = arguments.dropFirst()
        switch program {
        case .claude, .cursor:
            // Flags of one letter may be written as one word: "-pf".
            return words.contains("--print") || words.contains { $0.hasPrefix("-") && $0.contains("p") && $0.dropFirst().allSatisfy("cfp".contains) }
        case .codex:
            // "codex e" is "codex exec", which is a program of its own too. An "e" behind an option is that option's.
            let isShort = words.first == "e" || zip(words, words.dropFirst()).contains { $1 == "e" && !$0.hasPrefix("-") }
            return isShort || words.contains("exec") || words.contains("review") || (arguments.first.map { ($0 as NSString).lastPathComponent.hasPrefix("codex-exec") } ?? false)
        case .gemini: return words.contains("-p") || words.contains("--prompt")
        }
    }

    /// Whether a program writes this Claude Code's prompts: an editor, or a script.
    private static func isFed(_ arguments: [String]) -> Bool { arguments.dropFirst().contains { $0.hasPrefix("--input-format") } }

    /// Whether this is a chat to type in, and no run of one prompt or of a program. nil: that cannot be seen, or not yet, as
    /// with a chat of Codex's service whose thread is not written down.
    public static func isConversation(_ program: Program, arguments: [String], entrypoint: String?, thread: Data?) -> Bool? {
        guard !arguments.isEmpty else { return nil }
        if program == .codex, arguments.dropFirst().contains("app-server") { return thread == nil ? nil : true }
        return entrypoint?.hasPrefix("sdk") != true && !isPrint(program, arguments: arguments) && !(program == .claude && isFed(arguments))
    }

    /// Who a chat is from, now that it was looked at who started it in the process it runs in. `isConversation`: see there.
    /// `wasAutomatic`: what it was before that process; nil for one that is new.
    public static func settled(_ start: Starter?, isConversation: Bool?, wasAutomatic: @autoclosure () -> Bool?) -> Starter? {
        switch start {
        case .person: return .person
        // A script that goes on with a chat of yours does not make it the script's.
        case .chat, .script: return wasAutomatic() == false ? .person : start
        case nil:
            guard let isConversation, let wasAutomatic = wasAutomatic() else { return nil }
            // The same when nobody can be named for it. And a run that is now a chat to type in, as Claude Code keeps them in
            // its background: you go on with it.
            return isConversation == wasAutomatic ? .person : nil
        }
    }
}

/// The user's own agent app. Its service ("factoryd") runs the agents, and nothing above it says who asked: it lives on by
/// itself, and one service runs what the user types and what the app begins. Its place tells when it says no word itself.
enum AgentFactory {
    enum Place { case installed, built }

    /// Where the service that runs the agent at `chain[own]` lies; nil when it is not the one that does.
    static func place(above own: Int, in chain: [RunProcess]) -> Place? {
        RunStart.clients(own, in: chain).first.flatMap { ($0.path as NSString).lastPathComponent == "factoryd" ? place($0.path) : nil }
    }

    /// In an app, and wherever else it was installed (on PATH), it is in use: its chats are the user's. From a build's folder
    /// or a temporary one it is being tried out, mostly by tests: automatic.
    static func place(_ path: String) -> Place {
        if path.contains(".app/Contents/") { return .installed }
        let folders = path.split(separator: "/").dropLast()
        let isBuilt = folders.contains("target") || folders.last.map { ["debug", "release", "deps"].contains($0) } ?? false
        return isBuilt || ["/tmp/", "/private/tmp/", "/var/folders/", "/private/var/folders/"].contains(where: path.hasPrefix) ? .built : .installed
    }
}

/// What the first line of a Codex thread's file says about its start.
public enum CodexThread {
    /// `line`: the thread's `session_meta`. A thread another one started (a helper, a guardian's look) names its parent. The
    /// kind is any word the thread's starter likes ("agent-factory:person"): one not known here makes it no helper.
    public static func origin(_ line: Data) -> RunStart.Origin? {
        guard let meta = meta(line) else { return nil }
        let parent = ParentLinks.explicit(meta["parent_thread_id"] as? String, own: ""), kind = meta["thread_source"] as? String ?? "user"
        let isHelper = (meta["source"] as? [String: Any])?["subagent"] != nil || helpers.contains(kind) || kind != "user" && parent != nil
        return isHelper ? RunStart.Origin(starter: .chat, parent: parent.map { "codex-" + $0 }) : nil
    }

    private static let helpers: Set<String> = ["subagent", "guardian_review", "memory_consolidation"]

    /// What Agent Factory says of a thread as it starts one: "agent-factory:person", "agent-factory:script" or
    /// "agent-factory:chat:<the chat above, by the notch's id>".
    static func said(_ line: Data, chat id: String) -> RunStart.Origin? {
        guard let kind = meta(line)?["thread_source"] as? String, kind.hasPrefix("agent-factory:") else { return nil }
        return RunStart.said(kind.dropFirst("agent-factory:".count), chat: id)
    }

    /// Whose a thread of Codex's service is, by the name of the program that asked for it. The user types in Codex's own and in
    /// the editors'; Agent Factory runs its threads by itself. A name not known here says nothing.
    static func starter(_ line: Data) -> Starter? {
        guard let name = meta(line)?["originator"] as? String else { return nil }
        if name == "agent-factory" { return .script }
        return ["codex-tui", "codex_vscode", "Codex Desktop"].contains(name) || name.hasPrefix("JetBrains") ? .person : nil
    }

    private static func meta(_ line: Data) -> [String: Any]? {
        ((try? JSONSerialization.jsonObject(with: line)) as? [String: Any])?["payload"] as? [String: Any]
    }

    /// The file's first line, up to `most` bytes.
    public static func firstLine(_ path: String, most: Int = 1 << 20) -> Data? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        var out = Data()
        while out.count < most, let more = try? handle.read(upToCount: 64 << 10), !more.isEmpty {
            out.append(more)
            if let end = out.firstIndex(of: 0x0A) { return out[..<end] }
        }
        return nil
    }
}

/// Whether the process a chat named still is that one.
public enum RunLife {
    /// `found`: when the process that holds the number now began; nil when there is none (it exited, or nobody has collected
    /// it yet). `began`: when the chat's own did, if it was noted. One that began after the chat's last word is another one.
    public static func isGone(found: Double?, began: Double?, lastReport: Double) -> Bool {
        guard let found else { return true }
        if let began { return abs(found - began) > 1 }
        return found > lastReport + 2
    }

    /// A command-line Cursor run of before its process was noted: it is over when no such process is left that could be it.
    /// `running`: when each command-line Cursor process nobody else claims began.
    public static func isOver(lastReport: Double, running: [Double]) -> Bool { !running.contains { $0 <= lastReport + 2 } }
}

/// Cursor's command line keeps its notes on a folder in `~/.cursor/projects/<the path, with a dash for each separator>`,
/// and may name that as the folder it works in.
public enum CursorFolder {
    private static let marker = "/.cursor/projects/"

    /// The folder the notes are about: nil when `path` is no such folder. What is no longer on disk keeps its last words.
    public static func real(_ path: String, list: (String) -> [String] = folders) -> String? {
        guard let hit = path.range(of: marker) else { return nil }
        let rest = path[hit.upperBound...].split(separator: "/", omittingEmptySubsequences: true)
        guard rest.count == 1, let name = rest.first else { return nil }
        return folder(named: String(name), list: list)
    }

    /// A path written with dashes, as far as the disk knows it; the words left over are its last part. Nil when it is not
    /// one: fewer than two of its folders are there.
    public static func folder(named name: String, list: (String) -> [String] = folders) -> String? {
        let all = words(name)
        guard all.count > 2, ["private", "Users", "tmp", "var", "Volumes", "opt", "home"].contains(all[0]) else { return nil }
        var best = (path: "", used: 0, depth: 0), looked = 0
        func walk(_ path: String, _ used: Int, _ depth: Int) {
            if used > best.used || used == best.used && depth < best.depth { best = (path, used, depth) }
            guard used < all.count, looked < 64 else { return }
            looked += 1
            let found = list(path.isEmpty ? "/" : path).compactMap { entry -> (String, Int)? in
                let own = words(entry)
                return own.isEmpty || own.count > all.count - used || Array(all[used..<(used + own.count)]) != own ? nil : (entry, own.count)
            }
            // The longest name first: "claude-notch-chats" before "claude".
            for (entry, count) in found.sorted(by: { ($1.1, $0.0) < ($0.1, $1.0) }) {
                walk(path + "/" + entry, used + count, depth + 1)
                if best.used == all.count { return }
            }
        }
        walk("", 0, 0)
        guard best.depth >= 2 else { return nil }
        return best.used == all.count ? best.path : best.path + "/" + all[best.used...].joined(separator: "-")
    }

    /// Whether `path` is the folder `name` stands for.
    public static func isSame(_ path: String, _ name: String) -> Bool { words(path) == words(name) }

    private static func words(_ text: String) -> [String] { text.split { !$0.isLetter && !$0.isNumber }.map(String.init) }
    public static func folders(_ path: String) -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] }
}

#if canImport(Darwin)
import Darwin

extension ProcessTree {
    /// One process now; nil once it is gone, or exited and not yet collected.
    public static func process(_ pid: Int32) -> RunProcess? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0, info.kp_proc.p_stat != 5 else { return nil }
        let began = info.kp_proc.p_un.__p_starttime
        var buffer = [CChar](repeating: 0, count: 4096)
        let path = proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : ""
        var out = RunProcess(pid: pid, parent: info.kp_eproc.e_ppid, group: info.kp_eproc.e_pgid,
                             start: Double(began.tv_sec) + Double(began.tv_usec) / 1_000_000, hasTerminal: info.kp_eproc.e_tdev != -1, path: path)
        // By its path: a shell may be called by another name ("sh", "-fish").
        if out.isShell || out.isPython, let arguments = arguments(pid) { out.isPrompt = RunProcess.isPrompt([path] + arguments.dropFirst()) }
        return out
    }

    /// A process's arguments, never the environment behind them. They are looked at for one flag and never kept.
    public static func arguments(_ pid: Int32) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > 4 else { return nil }
        let count = Int(buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        var at = 4
        while at < size, buffer[at] != 0 { at += 1 }
        while at < size, buffer[at] == 0 { at += 1 }
        var out: [String] = [], from = at
        while at < size, out.count < count {
            if buffer[at] == 0 { out.append(String(decoding: buffer[from..<at], as: UTF8.self)); from = at + 1 }
            at += 1
        }
        return out
    }

    /// The folder a process works in.
    public static func folder(_ pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return path.isEmpty ? nil : path
    }
}
#endif
