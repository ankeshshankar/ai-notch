import Foundation

/// A short-lived command asked in JSON, one object per line each way. It runs in a process group of its own, and that
/// whole group is ended before `ask` returns: `codex` is a Node script whose real program is a child of its own.
public enum JSONChild {
    public enum Outcome<Answer> {
        case answer(Answer)
        /// It could not be started, or it ended without answering.
        case ended
        case timedOut
    }

    /// Blocking: off the main thread only. `take` gets each message, may send more, and returns the answer when it has it.
    /// What the command prints on its error output is not read: it can hold anything.
    public static func ask<Answer>(_ path: String, _ arguments: [String], environment: [String: String], folder: String, first: [[String: Any]],
                                   timeout: Double, take: (_ message: [String: Any], _ send: ([String: Any]) -> Void) -> Answer?) -> Outcome<Answer> {
        func line(_ message: [String: Any]) -> Data { (try? JSONSerialization.data(withJSONObject: message)).map { $0 + [0x0A] } ?? Data() }
        return lines(path, arguments, environment: environment, folder: folder, first: first.map(line), timeout: timeout) { text, send in
            guard let message = (try? JSONSerialization.jsonObject(with: text)) as? [String: Any] else { return nil }
            return withoutActuallyEscaping(send) { send in take(message) { send(line($0)) } }
        }
    }

    /// The same for a command that answers in plain lines.
    public static func lines<Answer>(_ path: String, _ arguments: [String], environment: [String: String], folder: String, first: [Data] = [],
                                     timeout: Double, take: (_ line: Data, _ send: (Data) -> Void) -> Answer?) -> Outcome<Answer> {
        var toChild: [Int32] = [-1, -1], fromChild: [Int32] = [-1, -1]
        guard pipe(&toChild) == 0 else { return .ended }
        guard pipe(&fromChild) == 0 else { toChild.forEach { close($0) }; return .ended }
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, toChild[0], 0)
        posix_spawn_file_actions_adddup2(&actions, fromChild[1], 1)
        posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_addchdir(&actions, folder)
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // Its own group, none of the app's open files, and the signals as a new program expects them.
        var none = sigset_t(), all = sigset_t()
        sigemptyset(&none); sigfillset(&all)
        posix_spawnattr_setsigmask(&attributes, &none)
        posix_spawnattr_setsigdefault(&attributes, &all)
        posix_spawnattr_setpgroup(&attributes, 0)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF))

        var argv: [UnsafeMutablePointer<CChar>?] = ([path] + arguments).map { strdup($0) } + [nil]
        var envp: [UnsafeMutablePointer<CChar>?] = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (argv + envp).forEach { free($0) } }
        var pid: pid_t = 0
        let spawned = posix_spawn(&pid, path, &actions, &attributes, &argv, &envp)
        close(toChild[0]); close(fromChild[1])
        let input = toChild[1], output = fromChild[0]
        guard spawned == 0 else { close(input); close(output); return .ended }
        defer { end(pid) }
        defer { close(input); close(output) }

        // A command that is gone must not end the app with SIGPIPE, nor one that reads nothing hold it up.
        _ = fcntl(input, F_SETNOSIGPIPE, 1)
        _ = fcntl(input, F_SETFL, fcntl(input, F_GETFL) | O_NONBLOCK)
        let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(timeout * 1e9)
        func left() -> Int32 {
            let now = DispatchTime.now().uptimeNanoseconds
            return now >= deadline ? 0 : Int32(min((deadline - now) / 1_000_000 + 1, 60_000))
        }
        func send(_ line: Data) {
            line.withUnsafeBytes { bytes in
                var sent = 0
                while sent < bytes.count, left() > 0 {
                    let n = write(input, bytes.baseAddress! + sent, bytes.count - sent)
                    if n > 0 { sent += n; continue }
                    guard n < 0, errno == EAGAIN || errno == EINTR else { return }
                    var ready = pollfd(fd: input, events: Int16(POLLOUT), revents: 0)
                    _ = poll(&ready, 1, min(left(), 200))
                }
            }
        }
        first.forEach(send)

        var buffer = Data(), chunk = [UInt8](repeating: 0, count: 64 << 10)
        while true {
            let wait = left()
            guard wait > 0 else { return .timedOut }
            var ready = pollfd(fd: output, events: Int16(POLLIN), revents: 0)
            let events = poll(&ready, 1, wait)
            if events == 0 { return .timedOut }
            if events < 0 { if errno == EINTR { continue }; return .ended }
            let n = read(output, &chunk, chunk.count)
            if n < 0 { if errno == EINTR { continue }; return .ended }
            if n == 0 { return .ended }
            buffer.append(contentsOf: chunk[0..<n])
            while let newline = buffer.firstIndex(of: 0x0A) {
                let line = Data(buffer[buffer.startIndex..<newline])
                buffer = Data(buffer[buffer.index(after: newline)...])
                if let answer = take(line, send) { return .answer(answer) }
            }
            // No answer of these tools comes near this: something else is talking.
            if buffer.count > 32 << 20 { return .ended }
        }
    }

    /// Asks the group to end, and ends it after a second. The child is always waited for, so none stays behind as a zombie.
    private static func end(_ pid: pid_t) {
        kill(-pid, SIGTERM)
        var status: Int32 = 0, gone = false
        for _ in 0..<50 {
            if !gone, waitpid(pid, &status, WNOHANG) != 0 { gone = true }
            // The group is empty once its last member went too.
            if gone, kill(-pid, 0) != 0 { return }
            usleep(20_000)
        }
        kill(-pid, SIGKILL)
        if !gone { waitpid(pid, &status, 0) }
    }
}

/// The version each command said, by file. One that did not say it may only have been slow: it is asked again, but not each time.
public struct ToolVersions {
    public static let retry = 30.0
    private var known: [String: [Int]] = [:], missed: [String: Double] = [:]

    public init() {}

    public func version(_ key: String) -> [Int]? { known[key] }
    public func isDue(_ key: String, now: Double) -> Bool {
        guard known[key] == nil else { return false }
        // A time after now is from a clock that was wrong then.
        return missed[key].map { now - $0 >= Self.retry || now < $0 } ?? true
    }
    public mutating func took(_ version: [Int]?, for key: String, at now: Double) {
        known[key] = version
        missed[key] = version == nil ? now : nil
    }
}

/// Where a command may be when nothing says: an app has no login shell, so no PATH of the user's.
public enum ToolFinder {
    /// `codex`, wherever a package manager or an editor extension puts it. Every version of Node has its own.
    public static func codexCandidates(home: String) -> [String] {
        let files = FileManager.default
        func inside(_ folder: String, _ name: (String) -> Bool = { _ in true }, _ rest: String) -> [String] {
            ((try? files.contentsOfDirectory(atPath: folder)) ?? []).filter(name).sorted().map { "\(folder)/\($0)/\(rest)" }
        }
        var found = ["\(home)/.local/bin/codex", "/opt/homebrew/bin/codex", "/usr/local/bin/codex", "\(home)/.volta/bin/codex", "\(home)/.bun/bin/codex", "\(home)/.npm-global/bin/codex"]
        found += inside("\(home)/.nvm/versions/node", { $0.hasPrefix("v") }, "bin/codex")
        for editor in [".vscode", ".vscode-insiders", ".cursor", ".windsurf"] {
            for bin in inside("\(home)/\(editor)/extensions", { $0.hasPrefix("openai.chatgpt-") }, "bin") { found += inside(bin, { $0.hasPrefix("macos-") }, "codex") }
        }
        var seen = Set<String>()
        return found.filter { files.isExecutableFile(atPath: $0) && seen.insert(RealPath.of($0)).inserted }
    }

    /// "codex-cli 0.99.0-alpha.5" as numbers that sort: a release after its own alphas. nil: no version in it.
    public static func version(_ text: String) -> [Int]? {
        guard let range = text.range(of: #"\d+\.\d+\.\d+(-[A-Za-z]+(\.\d+)?)?"#, options: .regularExpression) else { return nil }
        let parts = text[range].split(separator: "-", maxSplits: 1)
        let numbers = parts[0].split(separator: ".").compactMap { Int($0) }
        guard numbers.count == 3 else { return nil }
        guard parts.count == 2 else { return numbers + [1, 0] }
        return numbers + [0, parts[1].split(separator: ".").last.flatMap { Int($0) } ?? 0]
    }

    /// The newest first; one that does not say its version is not tried.
    public static func newestFirst(_ found: [(path: String, version: [Int]?)]) -> [String] {
        found.compactMap { f in f.version.map { (f.path, $0) } }.sorted { $0.1 == $1.1 ? $0.0 < $1.0 : $1.1.lexicographicallyPrecedes($0.1) }.map(\.0)
    }

    /// The environment for one of these commands: the app's own, without a folder it was itself given, and with the
    /// places beside the command first (a Node script needs the `node` it was installed with).
    public static func environment(for path: String, tool: AccountTool, folder: String?, base: [String: String]) -> [String: String] {
        var env = base
        for tool in AccountTool.allCases { if let name = tool.folderVariable { env[name] = nil } }
        if let name = tool.folderVariable, let folder { env[name] = folder }
        let beside = [path, RealPath.of(path)].map { ($0 as NSString).deletingLastPathComponent }
        var seen = Set<String>()
        env["PATH"] = (beside + ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]).filter { seen.insert($0).inserted }.joined(separator: ":")
        return env
    }
}
