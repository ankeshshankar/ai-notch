import Darwin
import Foundation

/// A permission prompt the hook hands to the app, so it can be answered from the notch as well as
/// in the editor. The editor's own prompt stays up the whole time: whichever is answered first counts.
public struct ApprovalRequest: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var session: String
    /// The subagent asking, nil for the main thread, and its type.
    public var agent: String?
    public var agentType: String?
    public var tool: String
    /// The MCP server, for an MCP tool.
    public var server: String?
    /// What it acts on: the command, the file, the URL…, one line.
    public var detail: String
    /// What "Allow for session" adds, as Claude Code itself suggested it, with the destination set
    /// to the session; empty when it suggested nothing (an ask rule matched, for one).
    public var sessionRules: [String]
    public var since: Double
    /// For AskUserQuestion: the first question (kept for readers that know only one) and all of them.
    public var question: Question?
    public var questions: [Question]?
    /// The ask rule of your settings that covers this call (`Bash(git push *)`): then there is no
    /// "Allow for session", whatever Claude Code suggested.
    public var askRule: String?
    /// A few lines of what it changes: an edit's removed and added lines, the start of a file it
    /// writes, the start of a plan.
    public var preview: [PreviewLine]?

    public struct PreviewLine: Codable, Sendable, Equatable {
        public enum Kind: String, Codable, Sendable { case removed, added, context }
        public var kind: Kind
        public var text: String

        public init(_ kind: Kind, _ text: String) {
            self.kind = kind
            self.text = text
        }
    }

    /// Every question of this prompt, in the order Claude asked them.
    public var allQuestions: [Question] { questions ?? question.map { [$0] } ?? [] }

    /// The most questions one AskUserQuestion call carries, and the most options per question the
    /// notch lays out. A call outside these limits is left to the editor.
    public static let maxQuestions = 4
    public static let maxOptions = 6

    public struct Question: Codable, Sendable, Equatable {
        public var text: String
        public var header: String?
        public var options: [String]
        /// What Claude wrote about each option, in the order of `options` ("" for one without). Nil when no option has any,
        /// and from a hook older than this. Only for reading: the answer is always a label.
        public var descriptions: [String]?
        /// Several options may be picked; the answer is their labels joined with ", ".
        public var multiSelect: Bool

        /// The most of a description that is kept: four questions of six options stay far below `ApprovalSocket.maxLine`.
        public static let maxDescription = 500

        public init(text: String, header: String?, options: [String], descriptions: [String]? = nil, multiSelect: Bool = false) {
            self.text = text
            self.header = header
            self.options = options
            self.descriptions = descriptions
            self.multiSelect = multiSelect
        }

        /// What Claude wrote about the option, or nil when it wrote nothing.
        public func description(of option: String) -> String? {
            guard let descriptions, descriptions.count == options.count, let at = options.firstIndex(of: option), !descriptions[at].isEmpty else { return nil }
            return descriptions[at]
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            text = try c.decode(String.self, forKey: .text)
            header = try c.decodeIfPresent(String.self, forKey: .header)
            options = try c.decode([String].self, forKey: .options)
            descriptions = try? c.decodeIfPresent([String].self, forKey: .descriptions)
            multiSelect = try c.decodeIfPresent(Bool.self, forKey: .multiSelect) ?? false
        }

        /// The questions of an AskUserQuestion call that can be answered by picking options, or nil
        /// when any part is outside that (no text, fewer than two options, a repeated question or
        /// label, too many, or very long text): then the call is left to the editor, which also
        /// takes typed answers. Texts are kept whole, since the answer is keyed by the question text.
        public static func parse(toolInput input: [String: Any]) -> [Question]? {
            guard let raw = input["questions"] as? [[String: Any]], (1...ApprovalRequest.maxQuestions).contains(raw.count) else { return nil }
            var found: [Question] = []
            for item in raw {
                guard let text = item["question"] as? String, !text.isEmpty, text.count <= 1500 else { return nil }
                let offered = (item["options"] as? [[String: Any]] ?? []).filter { $0["label"] is String }
                let labels = offered.compactMap { $0["label"] as? String }
                guard (2...ApprovalRequest.maxOptions).contains(labels.count), Set(labels).count == labels.count,
                      labels.allSatisfy({ !$0.isEmpty && $0.count <= 200 }) else { return nil }
                let about = offered.map { plain($0["description"] as? String ?? "") }
                found.append(Question(text: text, header: item["header"] as? String, options: labels,
                                      descriptions: about.allSatisfy(\.isEmpty) ? nil : about, multiSelect: item["multiSelect"] as? Bool == true))
            }
            return Set(found.map(\.text)).count == found.count ? found : nil
        }

        /// A description on one line, cut at `maxDescription`.
        private static func plain(_ text: String) -> String {
            let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return line.count <= maxDescription ? line : line.prefix(maxDescription - 1).trimmingCharacters(in: .whitespaces) + "\u{2026}"
        }

        /// The `answers` Claude Code takes back: each question's text and the labels picked for
        /// it, joined with ", " in the order the options were listed. nil unless there is exactly
        /// one set of picks per question, each from that question's options (one for a
        /// single-select question, at least one for a multi-select one).
        public static func answers(picks: [[String]], for questions: [Question]) -> [String: String]? {
            guard !questions.isEmpty, picks.count == questions.count else { return nil }
            var answers: [String: String] = [:]
            for (question, picked) in zip(questions, picks) {
                guard Set(picked).count == picked.count, picked.allSatisfy(question.options.contains),
                      question.multiSelect ? !picked.isEmpty : picked.count == 1 else { return nil }
                answers[question.text] = question.options.filter(picked.contains).joined(separator: ", ")
            }
            return answers
        }
    }

    public init(id: String, session: String, agent: String?, agentType: String?, tool: String, server: String?,
                detail: String, sessionRules: [String], since: Double, question: Question? = nil, questions: [Question]? = nil,
                askRule: String? = nil, preview: [PreviewLine]? = nil) {
        self.askRule = askRule
        self.preview = preview
        self.id = id
        self.session = session
        self.agent = agent
        self.agentType = agentType
        self.tool = tool
        self.server = server
        self.detail = detail
        self.sessionRules = sessionRules
        self.since = since
        self.questions = questions
        self.question = question ?? questions?.first
    }
}

/// The app's answer. Only a click in the notch produces `allow` or `allowSession`; `withdraw`
/// (answered elsewhere) and a closed connection make the hook exit without a word.
public enum ApprovalDecision: String, Codable, Sendable {
    case allow, allowSession, deny, withdraw
    /// A question's option was picked: `ApprovalReply.answer`.
    case answer
}

public struct ApprovalReply: Codable, Sendable {
    public var id: String
    public var decision: ApprovalDecision
    /// The picked option's label, for `answer` to a single-select question.
    public var answer: String?
    /// For `answer` to any question prompt: the labels picked for each question, in question order.
    public var answers: [[String]]?

    public init(id: String, decision: ApprovalDecision, answer: String? = nil, answers: [[String]]? = nil) {
        self.id = id
        self.decision = decision
        self.answer = answer
        self.answers = answers
    }
}

/// A request the hook recorded in the session's state, so a later event can mark it answered.
public struct PendingPermission: Codable, Sendable, Equatable {
    public var id: String
    public var tool: String
    public var agent: String?
    public var since: Double

    public init(id: String, tool: String, agent: String?, since: Double) {
        self.id = id
        self.tool = tool
        self.agent = agent
        self.since = since
    }
}

/// The Unix domain socket between hook and app: `~/.claude/notch/approvals.sock`, 0600, and both
/// ends check that the other runs as this user.
public enum ApprovalSocket {
    /// `CLAUDE_NOTCH_SOCKET` points a dev run elsewhere; a preview uses its own so it never takes
    /// the installed app's.
    public static func path(preview: Bool = false) -> String {
        if let path = ProcessInfo.processInfo.environment["CLAUDE_NOTCH_SOCKET"], !path.isEmpty { return path }
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/notch").path
        return dir + (preview ? "/approvals-preview.sock" : "/approvals.sock")
    }

    /// The largest line either side reads.
    public static let maxLine = 256 * 1024

    private static func address(_ path: String) -> sockaddr_un? {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (index, byte) in bytes.enumerated() { raw[index] = byte }
            raw[bytes.count] = 0
        }
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return addr
    }

    /// Whether the process at the other end of `fd` runs as this user.
    public static func peerIsMe(_ fd: Int32) -> Bool {
        var uid: uid_t = 0
        var gid: gid_t = 0
        return getpeereid(fd, &uid, &gid) == 0 && uid == getuid()
    }

    /// The hook's side: a connection to the app, or nil when there is no app to ask (no socket,
    /// a socket that is not this user's alone, nobody listening, or not this user at the other end).
    public static func connect(to path: String) -> Int32? {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == getuid(),
              info.st_mode & 0o077 == 0, var addr = address(path) else { return nil }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        let connected = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0, peerIsMe(fd) else {
            close(fd)
            return nil
        }
        return fd
    }

    /// The app's side: a listening socket at `path`, readable and writable by this user only.
    public static func listen(at path: String) -> Int32? {
        guard var addr = address(path) else { return nil }
        // Another copy already answers at this path: leave it alone. Taking the path from a live
        // listener strands it (it keeps accepting on an unreachable socket) and every hook is refused.
        if isAnswering(path) { return nil }
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        // Created 0600 from the start, not chmod-ed after: no moment when another user could connect.
        let mask = umask(0o177)
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        umask(mask)
        guard bound == 0, chmod(path, 0o600) == 0, Darwin.listen(fd, 16) == 0 else {
            close(fd)
            return nil
        }
        return fd
    }

    /// Whether something accepts connections at `path` right now (a connection that sends nothing).
    public static func isAnswering(_ path: String) -> Bool {
        guard var addr = address(path) else { return false }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        let connected = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        return connected == 0
    }

    /// The inode of the file at `path`, nil when there is none.
    public static func inode(at path: String) -> UInt64? {
        var info = stat()
        return lstat(path, &info) == 0 ? UInt64(info.st_ino) : nil
    }

    /// Writes one JSON line; false if the other end is gone.
    @discardableResult
    public static func send<T: Encodable>(_ value: T, to fd: Int32) -> Bool {
        guard var data = try? JSONEncoder().encode(value) else { return false }
        data.append(0x0A)
        return data.withUnsafeBytes { raw -> Bool in
            var offset = 0
            while offset < raw.count {
                let written = write(fd, raw.baseAddress! + offset, raw.count - offset)
                if written <= 0 {
                    if written < 0, errno == EINTR { continue }
                    return false
                }
                offset += written
            }
            return true
        }
    }

    /// Reads one line (without its newline); nil at end of stream, on error, or past `maxLine`.
    /// Each side sends a single line, so nothing after the newline is kept.
    public static func readLine(from fd: Int32) -> Data? {
        var line = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while line.count <= maxLine {
            let count = read(fd, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return nil }
            if let newline = buffer[0..<count].firstIndex(of: 0x0A) {
                line.append(contentsOf: buffer[0..<newline])
                return line
            }
            line.append(contentsOf: buffer[0..<count])
        }
        return nil
    }
}
