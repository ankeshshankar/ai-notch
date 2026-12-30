import Foundation

/// What the log says you answered to a call that waited for you. Nothing here is worked out: a call the log says no more
/// of than that it came back has none.
public enum AgentReply: Equatable, Sendable {
    /// It was let through.
    case allowed
    case refused
    /// Your answer to each of its questions.
    case said([String])
    /// Its question was closed without an answer.
    case closed
}

/// One step of an agent: a tool call, from when it was made to when its answer came.
public struct AgentStep: Equatable, Sendable, Identifiable {
    public var id: String
    public var at: Double
    /// Nil while it runs, and for a call that never came back.
    public var end: Double?
    public var sort: AgentStepSort
    public var doing: String
    public var did: String
    public var isAsk: Bool
    public var tool = ""
    /// What it asked you (a question or a plan only).
    public var question: String?
    /// When it began to run, after your answer to its prompt: a chat's own log tells it.
    public var ran: Double?
    public var reply: AgentReply?

    public init(id: String, at: Double, end: Double? = nil, sort: AgentStepSort, doing: String, did: String, isAsk: Bool = false) {
        self.id = id; self.at = at; self.end = end; self.sort = sort; self.doing = doing; self.did = did; self.isAsk = isAsk
    }

    public func isOpen(at time: Double) -> Bool { at <= time && (end ?? .infinity) > time }
}

/// What one reply cost at the API's prices: the same sum the usage page makes of it. Nil: its model has no price here.
public struct AgentSpend: Equatable, Sendable {
    public var at: Double
    public var cost: Double?
    public init(at: Double, cost: Double?) { self.at = at; self.cost = cost }
}

/// What one log told so far. A value: the reader keeps its own and hands out copies.
public struct AgentHistory: Equatable, Sendable {
    /// When the present stretch of work began: a helper that rested half an hour or more and was sent on begins anew.
    public var from: Double?
    /// The newest line of any use.
    public var last: Double?
    /// When its turn ended, until it is given more to do.
    public var ended: Double?
    public var steps: [AgentStep] = []
    /// What it was given to do, or what you asked last (a chat).
    public var task: String?
    /// What you asked, by time (a chat only).
    public var asks: [(at: Double, text: String)] = []
    /// Its closing message: one line, and a passage of it.
    public var result: String?
    public var resultMore: String?
    public var model: String?
    /// Every reply once, by time.
    public var spends: [AgentSpend] = []
    public var cost: Double { spends.reduce(0) { $0 + ($1.cost ?? 0) } }

    public init() {}

    public static func == (a: AgentHistory, b: AgentHistory) -> Bool {
        a.from == b.from && a.last == b.last && a.ended == b.ended && a.task == b.task && a.result == b.result && a.model == b.model && a.spends == b.spends
            && a.steps == b.steps && a.asks.count == b.asks.count
    }
}

/// Reads the log of one agent, or of a chat itself: whole once, then only what was added.
public final class AgentLog {
    /// A rest this long begins a new stretch of work.
    public static let rest: Double = 1800
    /// Lines above this size are not parsed: only the call they answer and their time are looked up in them.
    static let bigLine = 128 << 10

    public let path: String
    public let isChat: Bool
    public private(set) var history = AgentHistory()
    public private(set) var bytesRead = 0
    private let since: Double
    private var offset: UInt64?
    private var inode: UInt64 = 0
    private var open: [String: Int] = [:]
    /// Where each reply stands in `spends`.
    private var replies: [String: Int] = [:]
    private var reply: String?

    /// `since`: a chat's log can be days long, so it is read from there on; a helper's always whole.
    public init(path: String, isChat: Bool = false, since: Double = 0) {
        self.path = path; self.isChat = isChat; self.since = since
    }

    /// Reads what was added since the last call. True when it told anything new.
    public func refresh() -> Bool {
        guard let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        var info = stat()
        guard fstat(handle.fileDescriptor, &info) == 0 else { return false }
        let size = UInt64(max(0, info.st_size))
        if inode != 0, inode != UInt64(info.st_ino) || size < offset ?? 0 { history = .init(); open = [:]; replies = [:]; reply = nil; offset = nil }
        inode = UInt64(info.st_ino)
        guard size > offset ?? 0 else { return false }
        var at = offset ?? (since > 0 ? DayTranscript.offset(of: since, in: handle, size: size) : 0)
        try? handle.seek(toOffset: at)
        var isNew = false, rest = Data()
        while true {
            let more: Bool = autoreleasepool {
                guard let chunk = try? handle.read(upToCount: 4 << 20), !chunk.isEmpty else { return false }
                bytesRead += chunk.count
                rest.append(chunk)
                var used = 0
                rest.withUnsafeBytes { bytes in
                    guard let base = bytes.baseAddress else { return }
                    // Only the new part can hold a line's end: what was left over had none.
                    var search = bytes.count - chunk.count
                    while search < bytes.count, let hit = memchr(base + search, 0x0A, bytes.count - search) {
                        let end = base.distance(to: UnsafeRawPointer(hit))
                        if take(UnsafeRawBufferPointer(start: base + used, count: end - used)) { isNew = true }
                        used = end + 1; search = used
                    }
                }
                at += UInt64(used)
                if used > 0 { rest = Data(rest.dropFirst(used)) }
                return true
            }
            if !more { break }
        }
        // A line still being written is read again next time.
        offset = at
        return isNew
    }

    // MARK: Lines

    private static let typed = Array("{\"type\":\"".utf8), assistant = Array("\"type\":\"assistant\"".utf8), user = Array("\"type\":\"user\"".utf8)
    private static let queued = Array("\"queued_command\"".utf8)
    private static let started = Array("\"toolUseId\":\"".utf8), accepted = Array("\"permissionDecision\":{\"decision\":\"accept\"".utf8)
    private static let callKey = Array("\"tool_use_id\":\"".utf8), timeKey = Array("\"timestamp\":\"".utf8)

    private static func find(_ needle: [UInt8], in line: UnsafeRawBufferPointer) -> Int? {
        guard let base = line.baseAddress, let hit = memmem(base, line.count, needle, needle.count) else { return nil }
        return base.distance(to: UnsafeRawPointer(hit))
    }

    private static func value(_ key: [UInt8], in line: UnsafeRawBufferPointer) -> String? {
        guard let at = find(key, in: line) else { return nil }
        let rest = line[(at + key.count)...].prefix(80)
        return rest.firstIndex(of: 0x22).map { String(decoding: rest[rest.startIndex..<$0], as: UTF8.self) }
    }

    /// Most of a log is requests as sent and hook output: passed over by their first bytes.
    private func take(_ line: UnsafeRawBufferPointer) -> Bool {
        guard line.count > 40 else { return false }
        if line.prefix(Self.typed.count).elementsEqual(Self.typed) {
            let kind = line[Self.typed.count...].prefix(12)
            if isChat, kind.elementsEqual("call-started".utf8) {
                if let id = Self.value(Self.started, in: line), let index = open[id], let at = DayTranscript.time(Self.value(Self.timeKey, in: line)) { history.steps[index].ran = at }
                return false
            }
            guard kind.starts(with: "user\"".utf8) || kind.starts(with: "assistant\"".utf8) || (isChat && kind.starts(with: "attachment".utf8) && Self.find(Self.queued, in: line) != nil) else { return false }
        } else if Self.find(Self.assistant, in: line) == nil, Self.find(Self.user, in: line) == nil, !(isChat && Self.find(Self.queued, in: line) != nil) { return false }
        // An answer with a picture or a long file in it: which call, and when, is all that is wanted.
        if line.count > Self.bigLine, let id = Self.value(Self.callKey, in: line), let at = DayTranscript.time(Self.value(Self.timeKey, in: line)) {
            return ended(id, at, Self.find(Self.accepted, in: line) == nil ? nil : .allowed)
        }
        return autoreleasepool {
            guard let base = line.baseAddress else { return false }
            let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: line.count, deallocator: .none)
            guard let entry = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let type = entry["type"] as? String,
                  !(isChat && (entry["isSidechain"] as? Bool == true || entry["forkedFrom"] != nil)),
                  let at = DayTranscript.time(entry["timestamp"]), at >= since else { return false }
            switch type {
            case "assistant": return assistant(entry, at)
            case "user": return user(entry, at)
            case "attachment":
                guard isChat, let text = Self.words(of: entry) else { return false }
                return asked(text, at)
            default: return false
            }
        }
    }

    private func touch(_ at: Double) {
        // A log that stopped short (the Mac slept, a limit was hit) has no end of turn. A call still open may be a long
        // command, so that silence counts as a rest only once it is hours long.
        let silence = at - (history.ended ?? history.last ?? at)
        if silence >= Self.rest, history.ended != nil || open.isEmpty || silence >= 4 * Self.rest { history.from = at }
        history.ended = nil
        if history.from == nil { history.from = at }
        history.last = max(history.last ?? at, at)
    }

    private func assistant(_ entry: [String: Any], _ at: Double) -> Bool {
        guard let message = entry["message"] as? [String: Any] else { return false }
        touch(at)
        // Every call of a reply is answered before the next reply: one still open then never came back.
        if let id = message["id"] as? String, id != reply {
            reply = id
            for index in open.values { history.steps[index].end = at }
            open = [:]
        }
        let model = message["model"] as? String ?? ""
        if !model.isEmpty, !model.hasPrefix("<") {
            history.model = model
            // A reply repeats its usage with every part of it: the latest counts, once.
            if let id = message["id"] as? String, let usage = message["usage"] as? [String: Any] {
                let spend = AgentSpend(at: at, cost: Pricing.rates(model, fast: false) == nil ? nil : Pricing.tally(model: model, usage: usage).cost)
                if let i = replies[id] { history.spends[i].cost = spend.cost } else { replies[id] = history.spends.count; history.spends.append(spend) }
            }
        }
        var text: String?
        for item in message["content"] as? [[String: Any]] ?? [] {
            switch item["type"] as? String {
            case "text": text = item["text"] as? String
            case "tool_use":
                guard let id = item["id"] as? String, let tool = item["name"] as? String, open[id] == nil else { continue }
                let input = item["input"] as? [String: Any] ?? [:], words = AgentStepWords.of(tool: tool, input: input)
                open[id] = history.steps.count
                var step = AgentStep(id: id, at: at, sort: words.sort, doing: words.doing, did: words.did, isAsk: words.isAsk)
                step.tool = tool
                if words.isAsk { step.question = AgentStepWords.question(tool: tool, input: input) }
                history.steps.append(step)
            default: break
            }
        }
        if message["stop_reason"] as? String == "end_turn" {
            history.ended = at
            if let text {
                history.result = AgentText.line(text)
                history.resultMore = AgentText.passage(text)
            }
        }
        return true
    }

    private func user(_ entry: [String: Any], _ at: Double) -> Bool {
        guard let message = entry["message"] as? [String: Any] else { return false }
        let items = message["content"] as? [[String: Any]] ?? []
        var isAnswer = false, isNew = false
        for item in items where item["type"] as? String == "tool_result" {
            isAnswer = true
            if let id = item["tool_use_id"] as? String, ended(id, at, reply(to: id, entry, item)) { isNew = true }
        }
        if isAnswer { return isNew }
        guard entry["isCompactSummary"] as? Bool != true, entry["isVisibleInTranscriptOnly"] as? Bool != true else { return false }
        let texts = Self.texts(message["content"])
        if texts.contains(where: { $0.hasPrefix("[Request interrupted by user") }) {
            open = [:]
            history.ended = at
            return true
        }
        let origin = (entry["origin"] as? [String: Any])?["kind"] as? String
        if isChat {
            guard let text = Self.words(of: entry) else { return false }
            return asked(text, at)
        }
        guard let text = texts.first(where: { !$0.hasPrefix("[Image") }), entry["isMeta"] as? Bool != true || origin != nil else { return false }
        // Its first message is its task; a later one sends it on.
        if history.steps.isEmpty, history.task == nil { history.task = AgentText.passage(text, limit: 260) }
        touch(at)
        return true
    }

    private static func texts(_ content: Any?) -> [String] {
        (content as? String).map { [$0] } ?? (content as? [[String: Any]] ?? []).compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
    }

    /// What you wrote in a line of a chat's log, sent at once or while it worked, with or without a picture. Nil for
    /// everything else that comes in your name: answers of tools, notifications, reminders, commands, summaries.
    private static func words(of entry: [String: Any]) -> String? {
        let isQueued = entry["type"] as? String == "attachment", item = (isQueued ? entry["attachment"] : entry) as? [String: Any] ?? [:]
        guard entry["isSidechain"] as? Bool != true, entry["forkedFrom"] == nil, item["isMeta"] as? Bool != true, item["isCompactSummary"] as? Bool != true,
              item["isVisibleInTranscriptOnly"] as? Bool != true, (item["origin"] as? [String: Any])?["kind"] as? String ?? "human" == "human" else { return nil }
        if isQueued, item["type"] as? String != "queued_command" { return nil }
        let content = isQueued ? item["prompt"] : (item["message"] as? [String: Any])?["content"]
        if (content as? [[String: Any]])?.contains(where: { $0["type"] as? String == "tool_result" }) == true { return nil }
        return texts(content).first { text in
            let text = text.drop(while: \.isWhitespace)
            return !text.isEmpty && !["<", "[Image", "[Request interrupted", "[SYSTEM"].contains { text.hasPrefix($0) }
        }
    }

    /// The last thing you wrote in a chat before a moment, however long before: read from there backwards, until found.
    public static func lastAsk(in path: String, before: Double) -> (at: Double, text: String)? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        var info = stat()
        guard fstat(handle.fileDescriptor, &info) == 0, info.st_size > 0 else { return nil }
        // From the log's end: the offset of a time is only a safe place to read on from, megabytes early in a log of long
        // lines, and what you wrote in between would be missed. The lines' own times decide.
        var end = UInt64(info.st_size), rest = Data()
        while end > 0 || !rest.isEmpty {
            let from = end > 4 << 20 ? end - 4 << 20 : 0
            let found: (at: Double, text: String)? = autoreleasepool {
                if end > 0 {
                    try? handle.seek(toOffset: from)
                    guard let chunk = try? handle.read(upToCount: Int(end - from)) else { return nil }
                    rest = chunk + rest
                }
                // Its first line began in the part before, unless there is none.
                let first = from == 0 ? 0 : rest.firstIndex(of: 0x0A).map { $0 + 1 } ?? rest.count
                let hit = rest.withUnsafeBytes { bytes -> (at: Double, text: String)? in
                    guard let base = bytes.baseAddress else { return nil }
                    var stop = bytes.count
                    while stop > first {
                        var start = stop - 1
                        while start > first, bytes[start - 1] != 0x0A { start -= 1 }
                        let line = UnsafeRawBufferPointer(start: base + start, count: stop - start)
                        stop = start
                        if let ask = ask(in: line, before: before) { return ask }
                    }
                    return nil
                }
                rest = from == 0 ? Data() : Data(rest.prefix(first))
                return hit
            }
            if let found { return found }
            end = from
        }
        return nil
    }

    private static func ask(in line: UnsafeRawBufferPointer, before: Double) -> (at: Double, text: String)? {
        guard line.count > 40, let base = line.baseAddress, find(user, in: line) != nil || find(queued, in: line) != nil, find(callKey, in: line) == nil else { return nil }
        return autoreleasepool {
            let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: line.count, deallocator: .none)
            guard let entry = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], ["user", "attachment"].contains(entry["type"] as? String), let at = DayTranscript.time(entry["timestamp"]), at <= before,
                  let text = words(of: entry), let words = AgentText.passage(text, limit: 160) else { return nil }
            return (at, words)
        }
    }

    private func asked(_ text: String, _ at: Double) -> Bool {
        touch(at)
        if let words = AgentText.passage(text, limit: 160) { history.task = words; history.asks.append((at, words)) }
        return true
    }

    /// What you answered to a call, as far as its result says so.
    private func reply(to id: String, _ entry: [String: Any], _ item: [String: Any]) -> AgentReply? {
        guard let index = open[id] else { return nil }
        let decision = entry["permissionDecision"] as? [String: Any], source = decision?["source"] as? String
        var out: AgentReply?
        if entry["toolDenialKind"] as? String == "user-rejected" || source == "user_reject" { out = .refused }
        // A rule or a mode of Claude's settings let it through: not your answer.
        else if decision?["decision"] as? String == "accept", source != "config" { out = .allowed }
        // A no pressed in the notch comes from its hook.
        else if decision?["decision"] as? String == "reject", source == "hook" { out = .refused }
        else if item["is_error"] as? Bool == true, Self.texts(item["content"]).first?.hasPrefix("The user doesn't want to") == true { out = .refused }
        let step = history.steps[index]
        guard step.isAsk, step.tool != "ExitPlanMode" else { return out }
        if out == .refused { return .closed }
        guard let result = entry["toolUseResult"] as? [String: Any], let answers = result["answers"] as? [String: Any], !answers.isEmpty else { return nil }
        let order = (result["questions"] as? [[String: Any]] ?? []).compactMap { $0["question"] as? String }
        let keys = order.filter { answers[$0] != nil } + answers.keys.filter { !order.contains($0) }.sorted()
        return .said(keys.compactMap { AgentText.passage(answers[$0] as? String, limit: 60) })
    }

    private func ended(_ id: String, _ at: Double, _ reply: AgentReply?) -> Bool {
        guard let index = open.removeValue(forKey: id) else { return false }
        history.steps[index].end = at
        history.steps[index].reply = reply
        history.last = max(history.last ?? at, at)
        return true
    }
}
