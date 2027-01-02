import CryptoKit
import Foundation

/// The tools whose plan limits the app shows.
public enum AccountTool: String, Codable, CaseIterable, Sendable {
    case claude, codex, cursor

    public var title: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .cursor: "Cursor"
        }
    }

    /// The variable that points the tool's command at another folder; nil when it has none.
    public var folderVariable: String? {
        switch self {
        case .claude: "CLAUDE_CONFIG_DIR"
        case .codex: "CODEX_HOME"
        case .cursor: nil
        }
    }

    /// The folder the tool uses by itself, in the user's home.
    public var defaultFolder: String? {
        switch self {
        case .claude: ".claude"
        case .codex: ".codex"
        case .cursor: nil
        }
    }

    /// Where the tool keeps its chats inside its folder.
    public var logs: String? {
        switch self {
        case .claude: "projects"
        case .codex: "sessions"
        case .cursor: nil
        }
    }
}

extension AgentKind {
    /// The tool whose plan a session of this kind uses; nil: one the app knows no limits of.
    public var account: AccountTool? {
        switch self {
        case .claude: .claude
        case .codex: .codex
        case .cursor: .cursor
        default: nil
        }
    }
}

/// One sign-in of one tool: the tool's own folder, or another one the user added in Setup.
public struct AIAccount: Codable, Identifiable, Equatable, Hashable, Sendable {
    /// Stays the same when the account is renamed. The tool's own account has the tool's name.
    public var id: String
    public var tool: AccountTool
    /// The name the user gave; nil: none.
    public var name: String?
    /// nil: the folder the tool uses by itself.
    public var folder: String?

    public init(id: String, tool: AccountTool, name: String? = nil, folder: String? = nil) {
        self.id = id
        self.tool = tool
        self.name = name
        self.folder = folder
    }

    public static func standard(_ tool: AccountTool, name: String? = nil) -> AIAccount { AIAccount(id: tool.rawValue, tool: tool, name: name) }
    public var isStandard: Bool { folder == nil }

    /// The folder itself, as a path.
    public func path(home: String) -> String? { folder ?? tool.defaultFolder.map { home + "/" + $0 } }

    /// The one command that signs this folder in, for a terminal. Codex refuses a folder that is not there.
    public func signInCommand(home: String) -> String? {
        let login = switch tool { case .claude: "claude auth login"; case .codex: "codex login"; case .cursor: "" }
        guard !login.isEmpty else { return nil }
        guard let folder, let variable = tool.folderVariable else { return login }
        let short = Self.shellPath(folder, home: home)
        return (tool == .codex ? "mkdir -p \(short) && " : "") + "\(variable)=\(short) \(login)"
    }

    /// A path for a shell: `~/work` where nothing needs quoting, else in single quotes.
    static func shellPath(_ path: String, home: String) -> String {
        let plain = path.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) && $0.isASCII || "/._-+@%".unicodeScalars.contains($0) }
        guard plain else { return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}

/// `~/.claude/notch/accounts.json`: the accounts the user added and the names given, never a key or a sign-in.
public struct AccountList: Codable, Equatable, Sendable {
    public var accounts: [AIAccount]

    public init(accounts: [AIAccount] = []) { self.accounts = accounts }

    public static var url: URL { NotchPaths.sessions.deletingLastPathComponent().appendingPathComponent("accounts.json") }

    public static func load(_ url: URL = url) -> AccountList {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(AccountList.self, from: $0) } ?? AccountList()
    }

    @discardableResult public func save(_ url: URL = url) -> Bool { PrivateFile.write(self, to: url) }

    /// Every account to show: each tool's own first, then the added ones in the order they were added.
    public func all(has tools: Set<AccountTool>) -> [AIAccount] {
        AccountTool.allCases.flatMap { tool -> [AIAccount] in
            let own = accounts.filter { $0.tool == tool }
            let standard = tools.contains(tool) ? [AIAccount.standard(tool, name: own.first(where: \.isStandard)?.name)] : []
            return standard + own.filter { !$0.isStandard }
        }
    }

    public enum Problem: Error, Equatable, Sendable {
        case noName, notAPath, isAFile, usedAlready(String), own

        public var words: String {
            switch self {
            case .noName: "Give the account a name."
            case .notAPath: "Choose a folder."
            case .isAFile: "That is a file, not a folder."
            case .own: "The tool uses that folder already: it is in the list."
            case .usedAlready(let name): "That folder is in the list already, as \(name)."
            }
        }
    }

    /// Adds a folder. It may not be there yet: signing in makes it.
    public mutating func add(_ tool: AccountTool, name: String, folder: String, home: String, id: String = UUID().uuidString.prefix(8).lowercased()) -> Result<AIAccount, Problem> {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return .failure(.noName) }
        var path = folder.trimmingCharacters(in: .whitespacesAndNewlines)
        if path == "~" || path.hasPrefix("~/") { path = home + path.dropFirst() }
        guard tool.folderVariable != nil, path.hasPrefix("/"), path.count > 1 else { return .failure(.notAPath) }
        path = (path as NSString).standardizingPath
        var isFolder: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), !isFolder.boolValue { return .failure(.isAFile) }
        let real = RealPath.of(path)
        if let own = tool.defaultFolder, RealPath.of(home + "/" + own) == real { return .failure(.own) }
        if let known = accounts.first(where: { $0.tool == tool && $0.folder.map(RealPath.of) == real }) { return .failure(.usedAlready(known.name ?? "another account")) }
        let account = AIAccount(id: "\(tool.rawValue)-\(id)", tool: tool, name: name, folder: path)
        accounts.append(account)
        return .success(account)
    }

    /// An empty name takes the name of a tool's own account away; an added one keeps its old name.
    public mutating func rename(_ account: AIAccount, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let i = accounts.firstIndex(where: { $0.id == account.id }) {
            if !name.isEmpty { accounts[i].name = name } else if accounts[i].isStandard { accounts.remove(at: i) }
        } else if account.isStandard, !name.isEmpty {
            accounts.append(.standard(account.tool, name: name))
        }
    }

    /// Forgets an added folder; the folder itself is never touched.
    public mutating func remove(_ id: String) { accounts.removeAll { $0.id == id && !$0.isStandard } }
}

/// A folder that is a link, or is reached through one, by its one real path; the path itself when nothing is there yet.
public enum RealPath {
    public static func of(_ path: String) -> String {
        if let real = realpath(path, nil) {
            defer { free(real) }
            return String(cString: real)
        }
        // Not there yet: its nearest folder that is, so a link further up still counts.
        let parent = (path as NSString).deletingLastPathComponent
        guard parent.count < path.count, !parent.isEmpty else { return path }
        return (of(parent) as NSString).appendingPathComponent((path as NSString).lastPathComponent)
    }
}

/// An added folder seen from outside, without asking its tool.
public enum FolderState: Equatable, Sendable {
    case missing
    /// There since then, with no sign-in in it that can be seen (Codex can keep its own in the Keychain).
    case there(since: Double)
    case signedIn

    public static func of(_ folder: String, tool: AccountTool) -> FolderState {
        let files = FileManager.default
        var isFolder: ObjCBool = false
        guard files.fileExists(atPath: folder, isDirectory: &isFolder), isFolder.boolValue else { return .missing }
        let signedIn = switch tool {
        // Only whether the sign-in is there is looked at, never what it is.
        case .claude: (try? Data(contentsOf: URL(fileURLWithPath: folder + "/.claude.json"), options: .mappedIfSafe))?.range(of: Data("\"oauthAccount\"".utf8)) != nil
        case .codex: files.fileExists(atPath: folder + "/auth.json")
        case .cursor: false
        }
        if signedIn { return .signedIn }
        return .there(since: ((try? files.attributesOfItem(atPath: folder))?[.creationDate] as? Date)?.timeIntervalSince1970 ?? 0)
    }
}

/// Small files of the app's own, for the user only.
public enum PrivateFile {
    @discardableResult public static func write(_ value: some Encodable, to url: URL) -> Bool {
        guard let data = try? JSONEncoder.notch.encode(value) else { return false }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? data.write(to: url, options: .atomic)) != nil else { return false }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return true
    }
}

/// Where the added accounts keep their chats: read into the totals beside the tools' own folders.
public struct LogFolder: Equatable, Hashable, Sendable {
    public var account: String
    public var tool: AccountTool
    /// `<folder>/projects` or `<folder>/sessions`.
    public var path: String

    public init(account: String, tool: AccountTool, path: String) {
        self.account = account
        self.tool = tool
        self.path = path
    }

    /// The added folders with each real folder once: one that is, or is inside, a tool's own or an earlier one is left out.
    public static func added(_ accounts: [AIAccount], home: String) -> [LogFolder] {
        var taken = AccountTool.allCases.compactMap { tool -> String? in
            guard let folder = tool.defaultFolder, let logs = tool.logs else { return nil }
            return RealPath.of("\(home)/\(folder)/\(logs)")
        }
        var found: [LogFolder] = []
        for account in accounts {
            guard let folder = account.folder, let logs = account.tool.logs else { continue }
            let path = (folder as NSString).appendingPathComponent(logs), real = RealPath.of(path)
            guard !taken.contains(where: { real == $0 || real.hasPrefix($0 + "/") }) else { continue }
            taken.append(real)
            found.append(LogFolder(account: account.id, tool: account.tool, path: path))
        }
        return found
    }
}

/// A short mark of a workspace's id: enough to tell two apart, and the id itself is kept nowhere.
public enum Fingerprint {
    public static func of(_ id: String?) -> String? {
        guard let id, !id.isEmpty else { return nil }
        return SHA256.hash(data: Data(id.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
    }
}
