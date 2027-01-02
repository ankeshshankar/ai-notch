import Foundation

/// What a transcript has said about its background tasks so far. Lines go in one after the other, in the order they were
/// written; a task whose start is far back is still known when its end comes hours later.
struct BackgroundTaskReader {
    private struct Call { var kind: BackgroundKind; var command: String?; var description: String?; var timeoutMs: Int?; var persistent: Bool; var at: Double }
    /// Calls with no answer yet.
    private var calls: [String: Call] = [:]
    private var known: [String: ChatBackgroundTask] = [:]
    private var order: [String] = []
    private var stops: [String: Double] = [:]
    private var ends: [String: (end: BackgroundEnd, at: Double)] = [:]
    /// The descriptions Claude gave its commands, newest last (`CommandPlain.keep` of them).
    private(set) var notes: [CommandNote] = []

    /// Above this many, the half that finished first is forgotten.
    private static let most = 120

    /// In the order they started. A notification says how a task ended; a TaskStop call ends what it names when none came.
    /// What came before a task's start is about an earlier one of that id.
    var tasks: [ChatBackgroundTask] {
        order.compactMap { id in
            guard var task = known[id] else { return nil }
            if let end = ends[id], end.at >= task.startedAt { task.end = end.end; task.endedAt = end.at }
            else if let at = stops[id], at >= task.startedAt { task.end = .stopped; task.endedAt = at }
            return task
        }
    }

    // MARK: Which lines

    private static let movedMark = "moved to the background (ID:"
    private static let marks = ["run_in_background", "backgroundTaskId", "\"taskId\"", "isAsync", "running in background", "Monitor started", "Async agent launched", "TaskStop", "task-notification", "\"Monitor\"", movedMark, "resumedAgentId"].map { Array($0.utf8) }
    /// One of these is in each of them: most lines are passed over after five looks.
    private static let quick = ["ask", "background", "Async", "Monitor", "resumedAgent"].map { Array($0.utf8) }
    private static let bash = Array("\"Bash\"".utf8), described = Array("\"description\"".utf8)

    private static func has(_ needle: [UInt8], _ line: UnsafeRawBufferPointer) -> Bool {
        guard let base = line.baseAddress else { return false }
        return memmem(base, line.count, needle, needle.count) != nil
    }

    /// A line worth parsing: one in a few hundred. Looked at as bytes, so the rest is never decoded.
    static func isWanted(_ line: UnsafeRawBufferPointer, notes: Bool) -> Bool {
        quick.contains { has($0, line) } && marks.contains { has($0, line) } || notes && has(bash, line) && has(described, line)
    }

    // MARK: One line

    private static func time(_ entry: [String: Any]) -> Double { ISODate.seconds(entry["timestamp"] as? String) ?? 0 }

    private mutating func add(_ task: ChatBackgroundTask) {
        if known[task.id] == nil { order.append(task.id) }
        known[task.id] = task
        guard order.count > Self.most else { return }
        let ended = Set(tasks.filter { !$0.isRunning }.sorted { ($0.endedAt ?? 0) < ($1.endedAt ?? 0) }.prefix(Self.most / 2).map(\.id))
        order.removeAll { ended.contains($0) }
        for id in ended { known[id] = nil; ends[id] = nil; stops[id] = nil }
    }

    /// What a call says of itself: a command, a monitor or an agent; nil for every other tool.
    private static func call(_ item: [String: Any], at: Double) -> Call? {
        let input = item["input"] as? [String: Any], says = input?["description"] as? String, command = input?["command"] as? String
        return switch item["name"] as? String {
        case "Bash": Call(kind: .shell, command: command, description: says, timeoutMs: nil, persistent: false, at: at)
        case "Monitor": Call(kind: .monitor, command: command, description: says, timeoutMs: (input?["timeout_ms"] as? NSNumber)?.intValue, persistent: input?["persistent"] as? Bool == true, at: at)
        case "Agent", "Task": Call(kind: .agent, command: nil, description: says, timeoutMs: nil, persistent: false, at: at)
        default: nil
        }
    }

    /// The call with this id, in the line that made it.
    private static func call(_ id: String, in line: Data) -> Call? {
        guard let entry = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], let content = (entry["message"] as? [String: Any])?["content"] as? [[String: Any]],
              let item = content.first(where: { $0["type"] as? String == "tool_use" && $0["id"] as? String == id }) else { return nil }
        return call(item, at: time(entry))
    }

    /// The task a helper's command became when it was moved to the background: a line of its own that Claude Code adds, with the
    /// path of that task's output after it. Without the path it is a text about such a move.
    static func moved(in text: String) -> String? {
        for line in text.split(whereSeparator: \.isNewline) where line.hasPrefix("Command ") && line.contains(movedMark) {
            if let id = BackgroundTasks.after(movedMark, in: String(line)), text.contains("/tasks/\(id).output") { return id }
        }
        return nil
    }

    /// `notes`: also keep the descriptions of its Bash calls. `find`: the line of an earlier call, by its id. True when the line was about a task.
    mutating func take(_ line: Data, notes wantNotes: Bool = false, find: (String) -> Data? = { _ in nil }) -> Bool {
        guard line.withUnsafeBytes({ Self.isWanted($0, notes: wantNotes) }), let entry = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { return false }
        let at = Self.time(entry)
        let message = entry["message"] as? [String: Any]

        // A task-notification record: the task is over.
        let attachment = entry["attachment"] as? [String: Any]
        let notice: Any? = switch entry["type"] as? String {
        case "queue-operation": entry["operation"] as? String == "enqueue" ? entry["content"] : nil
        case "attachment": attachment?["commandMode"] as? String == "task-notification" || (attachment?["origin"] as? [String: Any])?["kind"] as? String == "task-notification" ? attachment?["prompt"] : nil
        default: (entry["origin"] as? [String: Any])?["kind"] as? String == "task-notification" ? message?["content"] : nil
        }
        if let notice {
            let text = BackgroundTasks.notificationText(notice)
            guard let id = BackgroundTasks.tag("task-id", in: text), let status = BackgroundTasks.tag("status", in: text) else { return false }
            ends[id] = (BackgroundEnd(rawValue: status) ?? .completed, at)
            return true
        }
        // Only the turns themselves: a record that keeps a copy of a request has no time of its own.
        guard entry["type"] as? String == "user" || entry["type"] as? String == "assistant", let content = message?["content"] as? [[String: Any]] else { return false }
        var isNew = false
        for item in content {
            switch item["type"] as? String {
            case "tool_use":
                guard let name = item["name"] as? String, let id = item["id"] as? String, let input = item["input"] as? [String: Any] else { continue }
                let background = input["run_in_background"] as? Bool == true
                if wantNotes, name == "Bash", let command = input["command"] as? String, let note = CommandPlain.note(command: command, description: input["description"] as? String, at: 0) {
                    notes = CommandPlain.adding(note, to: notes)
                }
                if name == "TaskStop", let task = input["task_id"] as? String { stops[task] = at; isNew = true }
                if background || name == "Monitor", let call = Self.call(item, at: at) { calls[id] = call }
            case "tool_result":
                isNew = answer(item, entry["toolUseResult"] as? [String: Any] ?? [:], at, find) || isNew
            default: break
            }
        }
        return isNew
    }

    /// The answer to a call. The record's `toolUseResult` carries the ids; a subagent's transcript has none, so the result's
    /// own text ("Command running in background with ID: …") says the same. A command the chat waited for can be moved to the
    /// background later (it took too long, or a message came): its call asked for nothing, so it is looked up only then.
    private mutating func answer(_ item: [String: Any], _ result: [String: Any], _ at: Double, _ find: (String) -> Data?) -> Bool {
        let text = BackgroundTasks.notificationText(item["content"]), asked = item["tool_use_id"] as? String
        var call = asked.flatMap { calls.removeValue(forKey: $0) }
        func plain(_ text: String?) -> String? { text.flatMap { CommandPlain.clean($0) } }
        func add(_ task: ChatBackgroundTask) { var task = task; task.answeredAt = at; self.add(task) }
        if let id = result["backgroundTaskId"] as? String ?? (call?.kind == .shell ? BackgroundTasks.after("Command running in background with ID:", in: text) : call == nil && result.isEmpty ? Self.moved(in: text).flatMap { known[$0] == nil ? $0 : nil } : nil) {
            let wasMoved = call == nil
            if wasMoved { call = asked.flatMap { id in find(id).flatMap { Self.call(id, in: $0) } } }
            var task = ChatBackgroundTask(id: id, kind: .shell, plain: plain(call?.description), command: call?.command, startedAt: call?.at ?? at,
                                          outputFile: result["backgroundOutputPath"] as? String ?? BackgroundTasks.path(after: "Output is being written to:", in: text))
            task.wasMoved = wasMoved
            add(task)
        } else if let id = result["taskId"] as? String ?? (call?.kind == .monitor ? BackgroundTasks.after("Monitor started (task", in: text) : nil) {
            add(ChatBackgroundTask(id: id, kind: .monitor, plain: plain(call?.description), command: call?.command, startedAt: call?.at ?? at,
                                   timeoutMs: (result["timeoutMs"] as? NSNumber)?.intValue ?? call?.timeoutMs,
                                   persistent: result["persistent"] as? Bool ?? call?.persistent ?? false))
        } else if let id = result["agentId"] as? String ?? (call?.kind == .agent && text.contains("Async agent launched") ? BackgroundTasks.after("agentId:", in: text) : nil),
                  result.isEmpty || result["isAsync"] as? Bool == true {
            add(ChatBackgroundTask(id: id, kind: .agent, plain: plain(call?.description ?? result["description"] as? String), startedAt: call?.at ?? at,
                                   outputFile: result["outputFile"] as? String))
        } else if let id = result["resumedAgentId"] as? String {
            // A message sent to a helper that had finished: it runs again from here, under its first name.
            add(ChatBackgroundTask(id: id, kind: .agent, plain: known[id]?.plain, startedAt: at, outputFile: known[id]?.outputFile))
        } else { return false }
        return true
    }
}

/// The background tasks of one transcript, however long ago each began: the log is read whole once, in chunks, then only
/// what was added. Not for the main thread: the first read of a long chat can be hundreds of MB.
public final class BackgroundTaskLog {
    /// The commands' descriptions are read this far back only: the notch looks them up for what runs now.
    static let notesTail: UInt64 = 512 << 10
    static let chunk = 1 << 20

    public let path: String
    public private(set) var bytesRead = 0
    public private(set) var tasks: [ChatBackgroundTask] = []
    /// The last `refresh` read the log to its end, an empty one too. Not so: what it does not name may run all the same.
    public private(set) var isRead = false
    public var notes: [CommandNote] { reader.notes }
    private var reader = BackgroundTaskReader()
    private var offset: UInt64 = 0
    private var inode: UInt64 = 0
    private var notesFrom: UInt64?
    /// The bytes just before `offset`: a log written anew under the same name, and longer than before, has others there.
    private var before = Data()

    public init(path: String) { self.path = path }

    /// Reads what was added since the last call. True when a task came, went or ended.
    @discardableResult
    public func refresh() -> Bool {
        isRead = false
        guard let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        var info = stat()
        guard fstat(handle.fileDescriptor, &info) == 0 else { return false }
        let size = UInt64(max(0, info.st_size)), was = tasks
        if inode != 0, inode != UInt64(info.st_ino) || size < offset || !isSame(handle) { reader = .init(); offset = 0; notesFrom = nil; before = Data() }
        inode = UInt64(info.st_ino)
        isRead = true
        if size > offset {
            let from = notesFrom ?? (size > Self.notesTail ? size - Self.notesTail : 0)
            notesFrom = from
            read(handle, notesFrom: from)
        }
        tasks = reader.tasks
        return tasks != was
    }

    private func isSame(_ handle: FileHandle) -> Bool {
        guard !before.isEmpty else { return true }
        try? handle.seek(toOffset: offset - UInt64(before.count))
        return (try? handle.read(upToCount: before.count)) == before
    }

    private func read(_ handle: FileHandle, notesFrom: UInt64) {
        try? handle.seek(toOffset: offset)
        var rest = Data()
        while true {
            let more: Bool = autoreleasepool {
                let chunk: Data
                do { chunk = try handle.read(upToCount: Self.chunk) ?? Data() } catch { isRead = false; return false }
                guard !chunk.isEmpty else { return false }
                bytesRead += chunk.count
                rest.append(chunk)
                var used = 0
                rest.withUnsafeBytes { bytes in
                    guard let base = bytes.baseAddress else { return }
                    // Only the new part can hold a line's end: what was left over had none.
                    var search = bytes.count - chunk.count
                    while search < bytes.count, let hit = memchr(base + search, 0x0A, bytes.count - search) {
                        let end = base.distance(to: UnsafeRawPointer(hit)), line = UnsafeRawBufferPointer(start: base + used, count: end - used)
                        let wantNotes = offset + UInt64(used) >= notesFrom
                        if line.count > 2, BackgroundTaskReader.isWanted(line, notes: wantNotes) {
                            let at = offset + UInt64(used)
                            autoreleasepool {
                                _ = reader.take(Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base + used), count: line.count, deallocator: .none), notes: wantNotes) {
                                    Self.call($0, before: at, in: handle.fileDescriptor)
                                }
                            }
                        }
                        used = end + 1; search = used
                    }
                    if used > 0 { before = Data(bytes[max(0, used - 64)..<used]) }
                }
                offset += UInt64(used)
                if used > 0 { rest = Data(rest.dropFirst(used)) }
                return true
            }
            if !more { break }
        }
        // A line still being written is read again next time.
    }

    /// The line of an earlier call: it stands a little before its answer, so the last part is looked at first. The place the
    /// log is read from does not move.
    private static func call(_ id: String, before end: UInt64, in file: Int32) -> Data? {
        let mark = Data("\"id\":\"\(id)\"".utf8)
        for size in [256 << 10, 8 << 20] as [UInt64] {
            let from = end > size ? end - size : 0
            var part = Data(count: Int(end - from))
            guard part.withUnsafeMutableBytes({ pread(file, $0.baseAddress, $0.count, off_t(from)) }) == part.count else { return nil }
            if let hit = part.range(of: mark, options: .backwards), let stop = part[hit.upperBound...].firstIndex(of: 0x0A) {
                if let start = part[..<hit.lowerBound].lastIndex(of: 0x0A) { return Data(part[(start + 1)..<stop]) }
                if from == 0 { return Data(part[..<stop]) }
            }
            if from == 0 { return nil }
        }
        return nil
    }
}
