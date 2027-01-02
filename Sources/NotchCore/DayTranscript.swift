import Foundation

/// A Claude Code chat's day read back from its transcript, as the same events the hook records. It is read once from
/// where the day begins, then only what was added. It never tells of a wait it has no proof of: a question or a plan
/// stands open from its call to its answer, and a permission prompt is counted only when the transcript says that a person
/// answered it and when the call began to run. Most prompts leave no such trace.
public final class DayTranscript {
    public let path: String
    public private(set) var events: [DayEvent] = []
    /// How Claude Code was started ("claude-vscode", "cli", "sdk-cli").
    public private(set) var entrypoint: String?
    /// The folder the chat worked in last.
    public private(set) var folder: String?
    public private(set) var chat: String?
    /// Prompts a person sent, and those that name nobody as their origin, as a script's do (`claude -p`). VS Code has sent a
    /// person's without a name too, ten in a row: so only one, in a chat read from its start, is a script's.
    private var fromPerson = 0, fromNobody = 0, isCut = false
    /// Run by a script, with nobody to talk to.
    public var isHeadless: Bool { entrypoint?.hasPrefix("sdk") == true || fromNobody == 1 && fromPerson == 0 && !isCut }
    public private(set) var bytesRead = 0
    private var title: (custom: String?, ai: String?)
    private var offset: UInt64?
    private var since: Double
    private var inode: UInt64 = 0

    /// Calls made and not yet begun or ended, to tell a prompt's wait: when, and which tool.
    private struct Made { var at: Double, tool: String, kind: DayStepKind, background: Bool }
    private var made: [String: Made] = [:]
    private var began: [String: Double] = [:]
    /// When the last call that is over ended: a prompt queued behind another call was not shown before that.
    private var ends: [(from: Double, to: Double)] = []

    public init(path: String, since: Double) {
        self.path = path
        self.since = since
    }

    /// The chat's name: your rename, else Claude Code's own title.
    public var name: String? { title.custom ?? title.ai }

    /// Reads what was added since the last call. True when it had anything new to tell.
    public func refresh() -> Bool {
        guard let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        var info = stat()
        guard fstat(handle.fileDescriptor, &info) == 0 else { return false }
        let size = UInt64(max(0, info.st_size))
        // Replaced, or written again shorter: from the start of the day once more.
        if inode != 0, inode != UInt64(info.st_ino) || size < offset ?? 0 { reset(since: since) }
        inode = UInt64(info.st_ino)
        guard size > offset ?? 0 else { return false }
        var at = offset ?? Self.offset(of: since, in: handle, size: size)
        let before = (events.count, name, isHeadless)
        if offset == nil { isCut = at > 0; fromPerson = 0; fromNobody = 0 }
        try? handle.seek(toOffset: at)
        var rest = Data()
        while true {
            let more: Bool = autoreleasepool {
                guard let chunk = try? handle.read(upToCount: 4 << 20), !chunk.isEmpty else { return false }
                bytesRead += chunk.count
                rest.append(chunk)
                guard let end = rest.lastIndex(of: 0x0A) else { return true }
                for line in rest[rest.startIndex...end].split(separator: 0x0A) { autoreleasepool { take(line) } }
                at += UInt64(end - rest.startIndex + 1)
                rest = Data(rest[(end + 1)...])
                return true
            }
            if !more { break }
        }
        // A line still being written is read again next time.
        offset = at
        return (events.count, name, isHeadless) != before
    }

    /// Reads again from an earlier time: a request still open at midnight began the day before.
    public func reset(since: Double) {
        self.since = since
        offset = nil; events = []; made = [:]; began = [:]; ends = []
    }

    public var readsSince: Double { since }

    // MARK: Finding the day

    /// The byte to begin at for events from `time` on. A transcript runs in time order but for short stretches, so a
    /// look at each megabyte finds the last one before which everything is older.
    static func offset(of time: Double, in handle: FileHandle, size: UInt64) -> UInt64 {
        let step: UInt64 = 1 << 20
        guard size > step else { return 0 }
        let mark = stamp(time), needle = Data("\"timestamp\":\"".utf8)
        var good: UInt64 = 0, at: UInt64 = 0
        while at < size {
            try? handle.seek(toOffset: at)
            guard let block = try? handle.read(upToCount: 64 << 10), !block.isEmpty else { break }
            var newest = "", from = block.startIndex
            while let hit = block.range(of: needle, in: from..<block.endIndex) {
                from = hit.upperBound
                if block.endIndex - from >= 19 { newest = max(newest, String(decoding: block[from..<(from + 19)], as: UTF8.self)) }
            }
            // An hour of the day itself was reached: begin at the block before.
            if newest >= mark { break }
            if !newest.isEmpty { good = at }
            at += step
        }
        guard good > 0 else { return 0 }
        // The line the block begins in is cut: the next one is whole.
        try? handle.seek(toOffset: good)
        var from = good
        while let block = try? handle.read(upToCount: 1 << 20), !block.isEmpty {
            if let end = block.firstIndex(of: 0x0A) { return from + UInt64(end - block.startIndex + 1) }
            from += UInt64(block.count)
        }
        return good
    }

    /// "2026-12-23T01:02:03", in UTC, as the transcript writes it.
    static func stamp(_ time: Double) -> String {
        var seconds = time_t(time), parts = tm()
        gmtime_r(&seconds, &parts)
        return String(format: "%04d-%02d-%02dT%02d:%02d:%02d", parts.tm_year + 1900, parts.tm_mon + 1, parts.tm_mday, parts.tm_hour, parts.tm_min, parts.tm_sec)
    }

    /// Seconds since 1970 of "2026-12-23T01:02:03.456Z". Read by hand: a date formatter is far slower, and there are thousands.
    static func time(_ text: Any?) -> Double? {
        guard let text = text as? String else { return nil }
        let u = Array(text.utf8)
        guard u.count >= 20, u[4] == 45, u[10] == 84, u.last == 90 else { return nil }
        func number(_ from: Int, _ count: Int) -> Int? {
            var n = 0
            for c in u[from..<(from + count)] { guard c >= 48, c <= 57 else { return nil }; n = n * 10 + Int(c - 48) }
            return n
        }
        guard let y = number(0, 4), let mo = number(5, 2), let d = number(8, 2), let h = number(11, 2), let mi = number(14, 2), let s = number(17, 2) else { return nil }
        var parts = tm()
        parts.tm_year = Int32(y - 1900); parts.tm_mon = Int32(mo - 1); parts.tm_mday = Int32(d)
        parts.tm_hour = Int32(h); parts.tm_min = Int32(mi); parts.tm_sec = Int32(s)
        var out = Double(timegm(&parts))
        if u[19] == 46, u.count > 21, let part = number(20, u.count - 21) { out += Double(part) / pow(10, Double(u.count - 21)) }
        return out
    }

    // MARK: Lines

    private static let kinds = ["\"tool_use\"", "\"tool_result\"", "\"end_turn\"", "\"queued_command\"", "\"isApiErrorMessage\"", "\"promptSource\"", "\"promptId\"", "\"refusal\"", "[Request interrupted by user"].map { Data($0.utf8) }
    private static let typed = Data("{\"type\":\"".utf8)
    private static let wanted = ["call-started\"", "ai-title\"", "custom-title\"", "user\"", "assistant\"", "attachment\""].map { Data($0.utf8) }

    /// Most of a transcript is of no use here (requests as sent, hook output, snapshots) and is passed over unparsed.
    private static func isOfUse(_ line: Data) -> Bool {
        if line.starts(with: typed) {
            let rest = line.dropFirst(typed.count).prefix(16)
            guard let hit = wanted.firstIndex(where: { rest.starts(with: $0) }) else { return false }
            if hit < 3 { return true }
        }
        return kinds.contains { line.range(of: $0) != nil }
    }

    private func take(_ line: Data) {
        guard Self.isOfUse(line), let entry = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], let type = entry["type"] as? String else { return }
        if type == "ai-title" { title.ai = (entry["aiTitle"] as? String) ?? title.ai; return }
        if type == "custom-title" { title.custom = (entry["customTitle"] as? String) ?? title.custom; return }
        // A copy's replayed history is the first chat's day, not this one's.
        guard entry["forkedFrom"] == nil, entry["isSidechain"] as? Bool != true, let at = Self.time(entry["timestamp"]) else { return }
        if chat == nil { chat = entry["sessionId"] as? String }
        if entrypoint == nil { entrypoint = entry["entrypoint"] as? String }
        if let cwd = entry["cwd"] as? String { folder = cwd }
        if type == "user" {
            let origin = (entry["origin"] as? [String: Any])?["kind"] as? String
            if origin == "human" { fromPerson += 1 } else if origin == nil, entry["isMeta"] == nil, entry["promptSource"] as? String == "sdk" { fromNobody += 1 }
        }
        // Before the day asked for: only the names above count.
        guard at >= since else { return }
        switch type {
        case "assistant": assistant(entry, at)
        case "user": user(entry, at)
        case "attachment": attachment(entry, at)
        case "call-started": if let id = entry["toolUseId"] as? String { began[id] = at }
        default: break
        }
    }

    private func assistant(_ entry: [String: Any], _ at: Double) {
        guard let message = entry["message"] as? [String: Any] else { return }
        for item in message["content"] as? [[String: Any]] ?? [] where item["type"] as? String == "tool_use" {
            guard let id = item["id"] as? String, let tool = item["name"] as? String else { continue }
            let input = item["input"] as? [String: Any] ?? [:]
            let step = DayWords.step(tool: tool, input: input)
            made[id] = Made(at: at, tool: tool, kind: step.kind, background: false)
            events.append(DayEvent(.step, at, id: id, text: step.phrase, kind: step.kind, tool: tool == "Task" ? "Agent" : tool))
            if step.kind == .ask { events.append(DayEvent(.wait, at, id: id, text: tool == "ExitPlanMode" ? "plan approval" : "your answer", tool: tool)) }
        }
        let stop = message["stop_reason"] as? String
        if entry["isApiErrorMessage"] as? Bool == true, stop != "tool_use" { events.append(DayEvent(.turnEnd, at, outcome: .failed)) }
        else if stop == "end_turn" { events.append(DayEvent(.turnEnd, at, outcome: .finished)) }
        else if stop == "refusal" { events.append(DayEvent(.turnEnd, at, outcome: .failed)) }
    }

    private func user(_ entry: [String: Any], _ at: Double) {
        guard let message = entry["message"] as? [String: Any] else { return }
        let items = message["content"] as? [[String: Any]] ?? []
        var isResult = false
        for item in items where item["type"] as? String == "tool_result" {
            isResult = true
            if let id = item["tool_use_id"] as? String { ended(id, entry, isError: item["is_error"] as? Bool == true, at) }
        }
        if isResult { return }
        guard entry["isCompactSummary"] as? Bool != true, entry["isVisibleInTranscriptOnly"] as? Bool != true else { return }
        let texts = (message["content"] as? String).map { [$0] } ?? items.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
        if texts.contains(where: { $0.hasPrefix("[Request interrupted by user") }) { events.append(DayEvent(.interrupt, at)); return }
        let origin = (entry["origin"] as? [String: Any])?["kind"] as? String
        prompt(texts, origin: origin, isMeta: entry["isMeta"] as? Bool == true,
               isScheduled: entry["turnOrigin"] as? String == "scheduled" && entry["promptSource"] != nil, isQueued: false, at)
    }

    /// Messages you sent while it worked, and background agents' reports taken in mid-turn. No hook tells of the first.
    private func attachment(_ entry: [String: Any], _ at: Double) {
        guard let item = entry["attachment"] as? [String: Any], item["type"] as? String == "queued_command" else { return }
        let texts = (item["prompt"] as? String).map { [$0] } ?? (item["prompt"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }
        prompt(texts, origin: (item["origin"] as? [String: Any])?["kind"] as? String, isMeta: item["isMeta"] as? Bool == true, isScheduled: false, isQueued: true, at)
    }

    private func prompt(_ texts: [String], origin: String?, isMeta: Bool, isScheduled: Bool, isQueued: Bool, _ at: Double) {
        if let report = texts.first(where: { $0.contains("<task-notification>") }) {
            if let call = Self.tagged("tool-use-id", in: report), made[call]?.background == true {
                let status = Self.tagged("status", in: report) ?? "completed"
                made[call] = nil
                events.append(DayEvent(.stepEnd, at, id: call, kind: .agent, tool: "Agent", outcome: status == "completed" ? .finished : status == "failed" ? .failed : .stopped))
            }
            events.append(DayEvent(.carryOn, at))
            return
        }
        if let origin, origin != "human" { events.append(DayEvent(.carryOn, at)); return }
        if isMeta, !isScheduled { return }
        if let text = texts.first(where: { !$0.hasPrefix("<") && !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            events.append(DayEvent(.request, at, id: "r\(Int(at * 1000))", text: DayWords.title(prompt: text), tool: isQueued ? "queued" : nil))
        } else if let command = texts.lazy.compactMap({ Self.tagged("command-name", in: $0) }).first {
            events.append(DayEvent(.request, at, id: "r\(Int(at * 1000))", text: DayWords.title(prompt: command.hasPrefix("/") ? command : "/" + command), tool: "command"))
        }
    }

    private func ended(_ id: String, _ entry: [String: Any], isError: Bool, _ at: Double) {
        guard let call = made[id] else { return }
        let result = entry["toolUseResult"] as? [String: Any]
        // A background agent's call returns at once; its run ends with its report.
        if call.kind == .agent, result?["status"] as? String == "async_launched" || result?["isAsync"] as? Bool == true {
            made[id]?.background = true
            return
        }
        made[id] = nil
        let decision = entry["permissionDecision"] as? [String: Any]
        let isRefused = entry["toolDenialKind"] != nil || decision?["decision"] as? String == "reject"
        let ended = entry["toolCallEnded"] as? String ?? ""
        let outcome: DayOutcome = isRefused || ended.hasPrefix("stopped") || ended == "refused" ? .stopped : isError ? .failed : .finished
        if call.kind == .ask {
            events.append(DayEvent(.waitEnd, at, id: id))
        } else if let go = began[id], decision?["source"] as? String == "user_temporary" {
            // You allowed this one call. It stood waiting from when it was made, or from when the call running then was over.
            let from = ends.reduce(call.at) { $1.from < go && $1.to < go ? max($0, $1.to) : $0 }
            if go - from >= 1 {
                events.append(DayEvent(.wait, from, id: id, text: "permission: \(Self.toolWords(call.tool))", tool: call.tool))
                events.append(DayEvent(.waitEnd, go, id: id))
            }
        }
        ends.append((call.at, at))
        if ends.count > 40 { ends.removeFirst() }
        events.append(DayEvent(.stepEnd, at, id: id, kind: call.kind, tool: call.tool, ran: call.kind == .ask ? nil : began[id], outcome: outcome))
        began[id] = nil
    }

    /// As the hook words it: the tool, or "<server> MCP".
    static func toolWords(_ tool: String) -> String {
        guard tool.hasPrefix("mcp__") else { return tool }
        return (tool.dropFirst(5).components(separatedBy: "__").first ?? "") + " MCP"
    }

    static func tagged(_ tag: String, in text: String) -> String? {
        guard let open = text.range(of: "<\(tag)>"), let close = text.range(of: "</\(tag)>", range: open.upperBound..<text.endIndex) else { return nil }
        return text[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
