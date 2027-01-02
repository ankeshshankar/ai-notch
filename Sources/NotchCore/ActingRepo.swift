import Foundation

/// The repository an agent is really working in, which can differ from the folder it started in (a session opened
/// in one repo that edits another, a Cursor window with several roots). Set from acting signals only: a write to a
/// file, a shell command naming a folder, a change of the working folder. A read, a search or a glob never counts,
/// so one look at another repo cannot flip a label. Pure and file-system based (no git process: the hook is fast).
public enum ActingRepo {
    /// Worktree folders named like this say nothing about their repository (the review worktrees are all `wt`).
    static let genericFolders: Set<String> = ["wt", "worktree", "worktrees", "work", "tree"]
    /// Tools whose path argument is a write.
    static let writeTools: Set<String> = ["Edit", "MultiEdit", "Write", "NotebookEdit", "StrReplace", "EditNotebook", "Delete"]
    static let shellTools: Set<String> = ["Bash", "Shell"]

    /// Temp, cache and tool-state folders are never a repository the agent works in.
    public static func isNoise(_ path: String) -> Bool {
        let p = WorkTree.real(path)
        let home = WorkTree.real(NSHomeDirectory())
        for prefix in ["/private/tmp", "/tmp", "/private/var/tmp", "/var/tmp", "/private/var/folders", "/var/folders", home + "/Library/Caches", home + "/.cache"] where p == prefix || p.hasPrefix(prefix + "/") { return true }
        return p.contains("/node_modules/") || p.contains("/.cache/")
    }

    /// The top-level folder of the checkout `path` (a file or folder, maybe not yet written) lies in; nil outside a
    /// repository or inside a noise folder.
    public static func root(of path: String) -> String? {
        guard !isNoise(path), let info = WorkTree.info(of: path) else { return nil }
        return info.root
    }

    /// The repository's name for a checkout root: its folder; for a linked worktree with a generic folder name
    /// (`wt`) the name of the repository the worktree belongs to.
    public static func name(of root: String) -> String {
        let folder = (root as NSString).lastPathComponent
        guard genericFolders.contains(folder), let info = WorkTree.info(of: root), info.isLinked else { return folder }
        var main = (info.common as NSString).deletingLastPathComponent
        if (info.common as NSString).lastPathComponent != ".git" { main = info.common }
        var name = (main as NSString).lastPathComponent
        if name.hasSuffix(".git") { name.removeLast(4) }
        return name.isEmpty ? folder : name
    }

    /// The path a write tool names, if this is one.
    public static func writePath(tool: String?, input: [String: Any]) -> String? {
        guard let tool, writeTools.contains(tool) else { return nil }
        for key in ["file_path", "notebook_path", "target_notebook", "path", "target_file"] {
            if let path = input[key] as? String, path.hasPrefix("/") { return path }
        }
        return nil
    }

    /// The repo root a tool call moves the agent into, or nil when it is no acting signal (a read, a search, a
    /// command that names no folder in a repository). `cwd` resolves relative folders of a shell command.
    public static func signal(tool: String?, input: [String: Any], cwd: String) -> String? {
        if let path = writePath(tool: tool, input: input) { return root(of: path) }
        if let tool, shellTools.contains(tool), let command = input["command"] as? String {
            let base = (input["working_directory"] as? String) ?? cwd
            return WorkTree.folders(inCommand: command, cwd: base).reversed().compactMap(root(of:)).first
        }
        return nil
    }
}
