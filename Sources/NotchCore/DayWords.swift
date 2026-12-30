import Foundation

/// What sort of work a step is. Neighbours of one sort are drawn as one step.
public enum DayStepKind: String, Codable, Sendable, CaseIterable {
    case read, edit, test, types, lint, build, commit, push, git, install, serve, web, data, files, agent, connector, plan, other
    /// A question or a plan put to you: a wait, never drawn as a step.
    case ask

    /// The words for several steps of this sort together; nil when it says nothing plain.
    public var phrase: String? {
        switch self {
        case .read: "Reading the code"
        case .edit: "Changing the code"
        case .test: "Running tests"
        case .types: "Checking types"
        case .lint: "Checking code style"
        case .build: "Building"
        case .commit: "Committing"
        case .push: "Pushing the code"
        case .git: "Looking at changes"
        case .install: "Installing packages"
        case .serve: "Starting the app"
        case .web: "Looking on the web"
        case .data: "Looking at data"
        case .files: "Moving files"
        case .agent: "Running agents"
        case .connector: "Using connected tools"
        case .plan: "Planning the work"
        case .other, .ask: nil
        }
    }
}

/// Short plain words for a request and a step, by fixed rules on this Mac: no model, no network. What you typed and the
/// commands that ran never go into them as they are. A title takes only ordinary words, a phrase comes from a fixed
/// list, or from the plain description Claude gave the command when that reads as a short sentence.
public enum DayWords {
    // MARK: Steps

    public static func step(tool: String, input: [String: Any] = [:]) -> (kind: DayStepKind, phrase: String?) {
        func result(_ kind: DayStepKind, _ phrase: String? = nil) -> (DayStepKind, String?) { (kind, phrase ?? kind.phrase) }
        if tool.hasPrefix("mcp__") || tool.hasPrefix("MCP:") { return result(.connector, connector(tool)) }
        switch tool {
        case "Bash", "Shell", "shell", "local_shell", "exec_command", "run_shell_command":
            let command = input["command"] as? String ?? (input["command"] as? [String])?.last ?? input["cmd"] as? String ?? ""
            let known = commandKind(command)
            if known != .other { return result(known) }
            return (.other, described(input["description"] as? String))
        case "Read", "Grep", "Glob", "LS", "NotebookRead", "SemanticSearch", "ReadLints", "read_file", "read_many_files", "list_directory",
             "search_file_content", "grep_search", "glob", "view_image":
            return result(.read)
        case "Edit", "Write", "MultiEdit", "NotebookEdit", "StrReplace", "EditNotebook", "Delete", "ApplyPatch", "apply_patch", "write_file", "replace":
            let file = ((input["file_path"] ?? input["path"] ?? input["notebook_path"]) as? String ?? "").lowercased()
            let name = (file as NSString).lastPathComponent
            if name.contains("test") || name.contains("spec.") { return result(.edit, "Writing tests") }
            if name.hasSuffix(".md") || name.hasSuffix(".mdx") || name.hasSuffix(".txt") { return result(.edit, "Writing documents") }
            return result(.edit)
        case "WebSearch", "WebFetch", "google_web_search", "web_fetch", "web_search": return result(.web)
        case "Agent", "Task": return result(.agent)
        case "AskUserQuestion", "ExitPlanMode", "AskQuestion": return (.ask, nil)
        case "Skill": return result(.plan, "Following a guide")
        case "TodoWrite", "TaskCreate", "TaskUpdate", "TaskList", "TaskGet", "ToolSearch", "EnterPlanMode", "update_plan", "write_todos":
            return result(.plan)
        default: return (.other, nil)
        }
    }

    /// "Using Figma" for a connector whose name is a plain word, else "Using connected tools".
    static func connector(_ tool: String) -> String? {
        guard tool.hasPrefix("mcp__") else { return nil }
        let server = tool.dropFirst(5).components(separatedBy: "__").first ?? ""
        let skip: Set<String> = ["claude", "ai", "mcp", "plugin", "server", "dev", "mode", "local", "remote", "engineering", "design", "code", "official"]
        let brands = ["posthog": "PostHog", "github": "GitHub", "gitlab": "GitLab", "vscode": "VS Code", "mongodb": "MongoDB", "clickup": "ClickUp"]
        let words = server.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { !skip.contains($0) }
        guard let last = words.last, !words.contains(where: { $0.contains(where: \.isNumber) }) else { return nil }
        if ["chrome", "playwright", "browser", "puppeteer", "devtools"].contains(where: words.contains) { return "Using the browser" }
        // "claude_ai_Google_Calendar": the product's whole name.
        if words.count == 2, words[0] == "google" { return "Using Google \(last.capitalized)" }
        guard (3...14).contains(last.count) else { return nil }
        return "Using \(brands[last] ?? last.capitalized)"
    }

    /// What a shell command is for, by the programs it runs: the most telling one of its parts. Quoted text and
    /// here-documents are cut first, so words inside a commit message are not read as commands.
    static func commandKind(_ command: String) -> DayStepKind {
        var kinds = Set<DayStepKind>()
        for part in parts(of: command) { if let kind = partKind(part) { kinds.insert(kind) } }
        let order: [DayStepKind] = [.push, .commit, .test, .types, .lint, .build, .install, .serve, .data, .web, .files, .git, .read]
        // A script nobody can name says more than the `ls` beside it.
        if kinds.contains(.other), !kinds.contains(where: { [.push, .commit, .test, .types, .lint, .build, .install, .serve].contains($0) }) { return .other }
        return order.first(where: kinds.contains) ?? .other
    }

    /// A command's simple commands, each as its words.
    static func parts(of command: String) -> [[String]] {
        var out: [[String]] = [], words: [String] = [], word = "", quote: Character?, escaped = false
        func endWord() { if !word.isEmpty { words.append(word); word = "" } }
        func endPart() { endWord(); if !words.isEmpty { out.append(words); words = [] } }
        for c in (command.range(of: "<<").map { String(command[..<$0.lowerBound]) } ?? command).prefix(4000) {
            if escaped { escaped = false; if c != "\n" { word.append(c) }; continue }
            if let q = quote { if c == q { quote = nil }; continue }
            switch c {
            case "\\": escaped = true
            case "'", "\"": quote = c; word.append("_")
            case ";", "|", "&", "\n", "(", ")": endPart()
            case " ", "\t": endWord()
            default: word.append(c)
            }
        }
        endPart()
        return out
    }

    /// Nil for the shell's own glue (`cd`, `echo`, `sleep`), which says nothing about the work.
    private static func partKind(_ all: [String]) -> DayStepKind? {
        var words = all[...]
        let wrappers: Set<String> = ["sudo", "nice", "time", "env", "command", "exec", "nohup", "timeout", "gtimeout", "npx", "bunx", "xargs", "then", "do", "else", "if", "while", "until", "!", "{"]
        // `A=b`, `sudo`, `timeout 60`, `nice -n 5`, `npx --yes`: what runs comes after them.
        while let w = words.first, wrappers.contains(w) || (w.contains("=") && !w.hasPrefix("-")) || (words.count < all.count && (w.hasPrefix("-") || w.first?.isNumber == true)) { words = words.dropFirst() }
        guard let first = words.first else { return nil }
        let program = (first as NSString).lastPathComponent.lowercased()
        let rest = words.dropFirst().filter { !$0.hasPrefix("-") }.map { $0.lowercased() }
        let sub = rest.first ?? ""
        func scripted(_ name: String) -> DayStepKind {
            let bits = Set(name.split { !$0.isLetter }.map(String.init))
            if !bits.isDisjoint(with: ["test", "tests", "selfcheck", "jest", "vitest", "maestro"]) || name.contains("e2e") { return .test }
            if !bits.isDisjoint(with: ["typecheck", "types", "tsc"]) || name.contains("type-check") { return .types }
            if !bits.isDisjoint(with: ["lint", "format", "prettier"]) { return .lint }
            if !bits.isDisjoint(with: ["build", "bundle", "compile"]) { return .build }
            if !bits.isDisjoint(with: ["start", "dev", "serve", "ios", "android"]) { return .serve }
            return .other
        }
        switch program {
        case "cd", "export", "set", "true", "false", "echo", "printf", "pwd", "exit", "source", ".", "fi", "done", "for", "case", "esac", "[", "test", "read", "sleep", "wait", "unset", "local", "return", "date", "which", "type":
            return nil
        case "ls", "cat", "head", "tail", "sed", "grep", "rg", "find", "fd", "wc", "tree", "stat", "file", "du", "df", "jq", "awk", "sort", "uniq", "cut", "tr", "diff", "less", "more", "basename", "dirname", "realpath", "shasum", "md5", "tee", "column", "nl", "strings", "plutil", "xxd":
            return .read
        case "jest", "vitest", "pytest", "maestro", "xctest", "rspec", "phpunit": return .test
        case "tsc", "mypy", "pyright", "tsgo": return .types
        case "eslint", "prettier", "biome", "swiftlint", "swiftformat", "ruff", "oxlint", "commitlint", "shellcheck", "black": return .lint
        case "xcodebuild", "make", "cmake", "ninja", "gradle", "gradlew", "swiftc", "clang", "gcc", "webpack", "esbuild", "rollup": return rest.contains("test") ? .test : .build
        case "swift", "cargo", "go", "flutter", "dart", "dotnet", "mvn", "bazel":
            switch sub {
            case "test": return .test
            case "build", "package", "compile": return .build
            case "analyze", "vet", "check": return .types
            case "format", "fmt", "clippy": return .lint
            case "pub", "get", "add", "mod": return .install
            default: return scripted((sub as NSString).lastPathComponent)
            }
        case "npm", "pnpm", "yarn", "bun", "turbo", "nx":
            let skipped = rest.filter { !["run", "exec", "dlx", "x"].contains($0) }
            guard let script = skipped.first else { return program == "yarn" ? .install : .other }
            if ["install", "i", "ci", "add", "remove", "update", "dedupe"].contains(script) { return .install }
            let named = partKind([script] + skipped.dropFirst())
            return named == nil || named == .other || named == .read ? scripted(script) : named
        case "pip", "pip3", "brew", "gem", "bundle", "pod", "uv", "poetry": return ["install", "add", "sync", "update", "upgrade"].contains(sub) ? .install : .other
        case "git":
            // `git -C <folder> commit`: the folder is dropped with its option.
            var words = Array(words.dropFirst())
            while let w = words.first, w.hasPrefix("-") { words.removeFirst(["-C", "-c", "--git-dir", "--work-tree"].contains(w) ? min(2, words.count) : 1) }
            switch words.first ?? "" {
            case "push": return .push
            case "commit", "add", "tag", "cherry-pick", "revert": return .commit
            default: return .git
            }
        case "gh", "glab": return .git
        case "curl", "wget", "http": return .web
        case "mongosh", "mongo", "psql", "mysql", "sqlite3", "redis-cli", "mongodump", "mongoexport": return .data
        case "rm", "mv", "cp", "mkdir", "touch", "chmod", "ln", "rsync", "zip", "unzip", "tar", "trash", "ditto": return .files
        case "expo", "next", "vite", "metro", "react-native": return sub == "start" || sub.hasPrefix("run") || sub == "dev" || sub.isEmpty ? .serve : scripted(sub)
        case "eas": return sub == "build" ? .build : .other
        case "docker": return sub == "build" ? .build : .other
        case "python", "python3", "node", "bash", "sh", "zsh", "ruby", "deno", "tsx", "ts-node", "osascript":
            return scripted((sub as NSString).lastPathComponent)
        default: return scripted(program)
        }
    }

    /// A command's own description as a phrase: "Check weekly limits for Claude" is "Checking weekly limits". Only a
    /// known verb first, and only ordinary words after it; anything else is nil, never a cut sentence.
    static func described(_ text: String?) -> String? {
        guard let text, let cleaned = CommandPlain.clean(text), !cleaned.hasSuffix("\u{2026}") else { return nil }
        var words = cleaned.split(separator: " ").map(String.init)
        guard let verb = words.first?.lowercased(), let doing = verbs[verb] ?? (verbs.values.contains(verb.capitalized) ? verb.capitalized : nil) else { return nil }
        // The first clause only.
        if let end = words.dropFirst().firstIndex(where: { joins.contains($0.lowercased()) || $0.contains("(") }) { words = Array(words[..<end]) }
        if let end = words.firstIndex(where: { $0.hasSuffix(",") || $0.hasSuffix(";") || $0.hasSuffix(":") }) { words = Array(words[...end]) }
        if words.count > 5, let end = words.dropFirst(2).firstIndex(where: { prepositions.contains($0.lowercased()) }) { words = Array(words[..<end]) }
        let rest = words.dropFirst().map { $0.trimmingCharacters(in: .punctuationCharacters) }
        guard (1...4).contains(rest.count), rest.allSatisfy(isPlain), !rest.contains(where: { secretCues.contains($0.lowercased()) }) else { return nil }
        let phrase = ([doing] + rest).joined(separator: " ")
        return phrase.count <= 40 ? phrase : nil
    }

    // MARK: Requests

    /// Two to four ordinary words of what you typed: "fix the search box on the home screen" is "Search box". Nil when it
    /// has none ("ok, go ahead"): the request then keeps the name of the one before it.
    public static func title(prompt: String) -> String? {
        let text = prompt.prefix(2000).trimmingCharacters(in: .whitespacesAndNewlines)
        // A slash command: its own name, never its arguments.
        if text.hasPrefix("/") {
            let name = text.dropFirst().prefix { !$0.isWhitespace }
            if !name.contains("/"), !name.contains("."), let last = name.split(separator: ":").last {
                let words = last.split { "-_".contains($0) }.map(String.init)
                if (1...4).contains(words.count), words.allSatisfy(isPlain) {
                    let title = words.joined(separator: " ").lowercased()
                    return (words.count == 1 ? "\(title) command" : title).capitalizedFirst
                }
            }
        }
        var inFence = false
        for line in text.split(whereSeparator: \.isNewline) {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { inFence.toggle(); continue }
            if inFence || line.hasPrefix(">") || line.hasPrefix("    ") || line.hasPrefix("\t") { continue }
            // Sentence by sentence, by hand: a regular expression costs the hook a millisecond.
            var sentence = ""
            for word in line.split(whereSeparator: \.isWhitespace) {
                sentence += (sentence.isEmpty ? "" : " ") + word
                guard let end = word.last, ".!?:;".contains(end) else { continue }
                if let title = title(sentence: sentence) { return title }
                sentence = ""
            }
            if let title = title(sentence: sentence) { return title }
        }
        return nil
    }

    private static func title(sentence: String) -> String? {
        var picked: [String] = [], isLink: [Bool] = [], leading: String?, afterSecret = 0
        for raw in sentence.split(whereSeparator: \.isWhitespace) {
            var word = raw.trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.symbols))
            let low = plainApostrophe(word.lowercased())
            let content = zip(picked, isLink).filter { !$0.1 }.count
            if content == 4 { break }
            // What follows "password", "token" and the like may be one.
            if afterSecret > 0 { afterSecret -= 1; if !fillers.contains(low) { continue } }
            if secretCues.contains(low) { afterSecret = 3 }
            // `PR #3403`, `issue 12`: the number is what names it.
            if let last = picked.last?.lowercased(), numbered.contains(last), word.count <= 5, !word.isEmpty, word.allSatisfy({ ("0"..."9").contains($0) }) {
                picked.append(word); isLink.append(false); continue
            }
            if isTicket(word) { word = word.uppercased() } else {
                guard isPlain(word) else { if content >= 2 { break } else { continue } }
                if prepositions.contains(low) || joins.contains(low) {
                    if content >= 2 { break }
                    if content == 1, isLink.last == false, prepositions.contains(low) { picked.append(low == "fro" ? "for" : low); isLink.append(true) }
                    continue
                }
                if fillers.contains(low) || isContraction(low) { continue }
                // A letter alone names nothing, except in "option b".
                if word.count == 1, !(picked.last.map { numbered.contains($0.lowercased()) } ?? false) { continue }
                // "Search box use the new icons": the title is named, and a second order begins.
                if content >= 2, orders.contains(low) { break }
                if picked.isEmpty, openers.contains(low) { leading = leading ?? word; continue }
            }
            picked.append(word)
            isLink.append(false)
            if raw.hasSuffix(","), content >= 1 { break }
        }
        while isLink.last == true { picked.removeLast(); isLink.removeLast() }
        // One word alone gets its verb back: "Fix login".
        if picked.count == 1, let leading { picked.insert(leading, at: 0) }
        guard picked.count >= 2 else { return nil }
        let words = picked.prefix(4).enumerated().map { i, w -> String in
            if let name = names[w.lowercased()] { return name }
            return i == 0 ? w.capitalizedFirst : (w == w.uppercased() || w.dropFirst().contains(where: \.isUppercase) ? w : w.lowercased())
        }
        return words.joined(separator: " ")
    }

    /// An ordinary word: letters (a hyphen or apostrophe inside), short, not a jumble of cases as a key is.
    static func isPlain(_ word: String) -> Bool {
        guard (1...16).contains(word.count), word.first?.isLetter == true, word.last?.isLetter == true,
              word.allSatisfy({ $0.isLetter || $0 == "-" || $0 == "'" || $0 == "\u{2019}" }) else { return false }
        // "PostHog" and "iOS" change case once or twice, a random key all the time.
        var changes = 0, last: Bool?
        for c in word where c.isLetter { let up = c.isUppercase; if let last, last != up { changes += 1 }; last = up }
        return changes <= 3
    }

    private static func plainApostrophe(_ word: String) -> String { word.contains("\u{2019}") ? word.replacingOccurrences(of: "\u{2019}", with: "'") : word }

    /// "we'll", "you're", "shouldn't": they carry nothing. A name's "'s" stays ("today's" and "Expo's" are not these).
    static func isContraction(_ low: String) -> Bool {
        guard low.contains("'") else { return false }
        return ["n't", "'ll", "'re", "'ve", "'d", "'m"].contains(where: low.hasSuffix) || ["that's", "what's", "there's", "here's", "he's", "she's", "who's", "how's", "where's"].contains(low)
    }

    /// "ENG-1034".
    static func isTicket(_ word: String) -> Bool {
        let bits = word.split(separator: "-", omittingEmptySubsequences: false)
        return bits.count == 2 && (2...6).contains(bits[0].count) && bits[0].allSatisfy { $0.isASCII && $0.isUppercase } && (1...5).contains(bits[1].count) && bits[1].allSatisfy { ("0"..."9").contains($0) }
    }

    private static let numbered: Set<String> = ["pr", "issue", "build", "ticket", "step", "phase", "version", "bug", "option", "point"]
    static let secretCues: Set<String> = ["password", "passwd", "pwd", "passcode", "token", "tokens", "secret", "secrets", "key", "keys", "otp", "pin", "credential", "credentials", "bearer", "username", "apikey", "passphrase"]
    private static let prepositions: Set<String> = ["on", "in", "at", "for", "from", "to", "with", "of", "into", "by", "under", "over", "after", "before", "between", "using", "via", "per", "inside", "without", "against", "across", "through", "about", "fro"]
    private static let joins: Set<String> = ["and", "or", "but", "so", "because", "then", "when", "if", "while", "that", "which", "where", "who", "whose", "once", "until", "unless", "aur", "ya", "lekin", "toh", "ki", "jab", "agar"]
    /// Words that carry nothing, in English and in Hindi written in Latin letters.
    private static let fillers: Set<String> = Set("""
    a an the this that these those it its it's i i'm i've we we're you your my our me us he she they them their his her is are was were be been being am \
    do does did done has have had can could would should will shall may might must not no don't doesn't didn't isn't aren't can't won't please pls plz kindly \
    just also now again still only very really too much more most some any all every each other another same such here there what why how whether \
    ok okay yes yeah yep no nope sure go ahead continue proceed thanks thank great good nice cool hi hey hello dear well actually basically maybe perhaps \
    like want wants wanted need needs needed let lets let's as than up out off down one first next \
    yeh ye yah woh wo hai hain tha thi ho hoga hogi raha rahi rahe ka ke ko se me mein main mai par pe bhi hi na nahi nhi nahin mat kya kyu kyun kaise kaisa \
    kar karo karke karna karni kardo karde do dono de dena diya diye gaya gayi gaye jo jaise ab abhi phir fir sab sabhi kuch koi ek iska iski isko uska uski usko \
    cannot dont doesnt didnt isnt arent cant wont shouldnt wouldnt couldnt im ive thats whats theres youre jsut hwo teh shoud \
    already today sometimes properly both bit anything everything something thing things \
    isme usme mujhe mera meri mere hum humko hame hamara apna apne aap tum tumhe bhai yaar acha accha theek thik haan han ji wala wale wali chahiye lo le liya
    """.split(whereSeparator: \.isWhitespace).map(String.init))
    /// Verbs a request opens with: what comes after them names it.
    private static let openers: Set<String> = Set("""
    fix add make update change check create build implement remove delete look see find show tell give get set run start try use write improve refactor \
    move rename review explain investigate debug handle ensure verify test help work redesign replace put keep open read clean finish complete
    """.split(whereSeparator: \.isWhitespace).map(String.init))
    /// Verbs that only ever begin an order; "fix", "check" or "build" may as well be the thing itself.
    private static let orders: Set<String> = ["use", "make", "give", "tell", "show", "get", "keep", "put", "say"]
    /// Names with a spelling of their own, however they were typed.
    private static let names: [String: String] = [
        "pr": "PR", "prs": "PRs", "ui": "UI", "api": "API", "apis": "APIs", "ai": "AI", "ci": "CI", "eas": "EAS", "aws": "AWS", "url": "URL", "urls": "URLs", "id": "ID", "ids": "IDs",
        "qa": "QA", "ota": "OTA", "mcp": "MCP", "vpn": "VPN", "pdf": "PDF", "ios": "iOS", "macos": "macOS", "iphone": "iPhone", "android": "Android", "github": "GitHub", "posthog": "PostHog",
        "datadog": "Datadog", "figma": "Figma", "claude": "Claude", "codex": "Codex", "testflight": "TestFlight",
    ]
    private static let verbs: [String: String] = [
        "check": "Checking", "list": "Listing", "show": "Looking at", "find": "Finding", "search": "Searching", "run": "Running", "read": "Reading",
        "view": "Looking at", "see": "Looking at", "look": "Looking", "inspect": "Inspecting", "count": "Counting", "compare": "Comparing", "measure": "Measuring",
        "verify": "Verifying", "test": "Testing", "build": "Building", "compile": "Compiling", "install": "Installing", "start": "Starting", "stop": "Stopping",
        "restart": "Restarting", "create": "Creating", "write": "Writing", "update": "Updating", "add": "Adding", "remove": "Removing", "delete": "Deleting",
        "clean": "Cleaning", "copy": "Copying", "move": "Moving", "rename": "Renaming", "get": "Getting", "fetch": "Fetching", "download": "Downloading",
        "extract": "Extracting", "parse": "Parsing", "print": "Printing", "open": "Opening", "launch": "Launching", "render": "Rendering", "generate": "Generating",
        "commit": "Committing", "push": "Pushing", "pull": "Pulling", "merge": "Merging", "deploy": "Deploying", "monitor": "Watching", "watch": "Watching",
        "wait": "Waiting", "review": "Reviewing", "analyze": "Analysing", "analyse": "Analysing", "summarize": "Summing up", "query": "Looking up",
        "confirm": "Confirming", "validate": "Checking", "replace": "Replacing", "apply": "Applying", "save": "Saving", "record": "Recording", "capture": "Capturing",
        "convert": "Converting", "format": "Formatting", "sync": "Syncing", "prepare": "Preparing", "locate": "Finding", "grep": "Searching", "examine": "Examining",
        "explore": "Exploring", "trace": "Tracing", "lint": "Checking", "execute": "Running", "kill": "Stopping", "reset": "Resetting", "restore": "Restoring",
    ]
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
