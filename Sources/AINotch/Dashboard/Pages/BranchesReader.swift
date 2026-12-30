import CoreServices
import DashCore
import Foundation
import NotchCore

/// What the app knows of a chat besides its logs: handed to the reader with every change.
struct BranchSource: Equatable, Sendable {
    struct Ask: Equatable, Sendable {
        /// Nil: the chat itself asks.
        var agent: String?
        var text: String
        var since: Double
        /// What it wants to use, for a prompt.
        var tool: String?
    }
    struct Work: Equatable, Sendable {
        var agent: String?
        var what: String
        var from: Double
        var to: Double?
    }

    /// All that is known of a prompt the notch does not hold.
    static let elsewhere = "Waits for you in its own window"

    var id: String
    /// The chat's own log; nil for a tool that keeps none this page can read.
    var transcript: String?
    var isWorking = false
    var startedAt = 0.0
    var turnStartedAt: Double?
    var finishedAt: Double?
    var firstPrompt: String?
    var model: String?
    var agents: [AgentNow] = []
    var asks: [Ask] = []
    var works: [Work] = []
}

/// Puts a chat's run together from the logs and the hooks' state. Off the main thread. A log is read whole once, then
/// only its new part; a run goes back over the agents that followed one another, not over the whole life of a chat.
actor BranchReader {
    /// Agents further apart than this are two runs.
    static let gap: Double = 1800
    /// How far back a run is read. An agent still at work is read from its start, up to `longest`.
    static let reach: Double = 4 * 3600, longest: Double = 12 * 3600

    private struct File {
        var path: String, id: String
        var born: Double, changed: Double
        var name: String?, type: String?, parent: String?, model: String?
        var isOver = false, wasStopped = false
    }

    private var id = ""
    private var files: [String: File] = [:]
    private var isListed = false
    private var logs: [String: AgentLog] = [:]
    private var chat: AgentLog?
    private var chatSince = 0.0
    /// The last thing you asked before the part of the chat's log that is read: looked up once.
    private var earlier: (before: Double, text: String?)?
    /// A wait for you: seen while this was open, or written down by the hooks before.
    private struct Wait { var tool: String?, text: String? = nil, from: Double, to: Double? = nil }
    /// By who asked: kept once answered, for the replay.
    private var asked: [String: [Wait]] = [:], told: [String: [Wait]] = [:]
    /// From when on the hooks' day log was read.
    private var toldSince = Double.infinity
    /// Everything read so far, for the check that only new parts are.
    var bytesRead: Int { logs.values.reduce(chat?.bytesRead ?? 0) { $0 + $1.bytesRead } }

    static func folder(of transcript: String) -> String { (transcript as NSString).deletingPathExtension + "/subagents" }

    static func real(_ path: String) -> String {
        guard let p = realpath(path, nil) else { return path }
        defer { free(p) }
        return String(cString: p)
    }

    /// The run as it is now. `changed`: the files that did, nil to look at all of them.
    func run(_ source: BranchSource, changed: Set<String>?, now: Double) -> BranchRun {
        if source.id != id { id = source.id; files = [:]; isListed = false; logs = [:]; chat = nil; asked = [:]; told = [:]; toldSince = .infinity; earlier = nil }
        // While nobody looked an answer can have come at any time: the day log knows when.
        if changed == nil { toldSince = .infinity; for who in asked.keys { asked[who]!.removeAll { w in w.to == nil && !Self.isOpen(w, who, source) } } }
        keepAsks(source, now)
        // The folder's watch tells real paths, whatever link leads here.
        let transcript = source.transcript.map(Self.real)
        let hooks = Dictionary(source.agents.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        if let transcript {
            // A new agent, or one whose notes changed (it ended), is a reason to look at the folder again.
            if !isListed || changed?.contains(where: { files[$0] == nil || $0.hasSuffix(".json") }) ?? true { list(Self.folder(of: transcript)) }
            else { for path in changed ?? [] { files[path]?.changed = now } }
        }

        func isLive(_ f: File) -> Bool { hooks[f.id]?.isRunning ?? (!f.isOver && now - f.changed < BranchRun.stuckAfter) }
        // From the newest back: what is at work, then whoever was over less than half an hour before the rest began.
        let turn = source.turnStartedAt ?? source.startedAt
        var start = files.isEmpty && source.agents.isEmpty || source.isWorking || (source.finishedAt ?? 0) > (files.values.map(\.changed).max() ?? 0) + Self.gap ? turn : Double.infinity
        let floor = max((source.isWorking ? now : max(source.finishedAt ?? 0, files.values.map(\.changed).max() ?? 0)) - Self.reach, 0)
        var agents: [BranchAgent] = []
        func take(_ f: File, isLive: Bool) {
            let log = logs[f.path] ?? AgentLog(path: f.path)
            if logs[f.path] == nil || changed?.contains(f.path) ?? true { _ = log.refresh() }
            logs[f.path] = log
            let agent = agent(f, log.history, hooks[f.id], isLive: isLive)
            agents.append(agent)
            start = min(start, max(agent.from, isLive ? now - Self.longest : floor))
        }
        let newest = files.values.sorted { ($0.changed, $0.id) > ($1.changed, $1.id) }
        for f in newest where isLive(f) { take(f, isLive: true) }
        for f in newest where !isLive(f) && f.changed > floor {
            guard start == .infinity || f.changed >= start - Self.gap else { break }
            take(f, isLive: false)
        }
        // One without a log: only what the hooks say of it now.
        let read = Set(agents.map(\.id))
        for a in source.agents where !read.contains(a.id) && files.values.first(where: { $0.id == a.id }) == nil && (a.isRunning || (a.endedAt ?? 0) >= max(floor, min(start, now) - Self.gap)) {
            agents.append(partial(a)); start = min(start, max(a.startedAt, floor))
        }
        if start == .infinity { start = turn }
        // An agent that was over before the run's start was only close to it by its file's time.
        agents.removeAll { ($0.to ?? .infinity) < start }

        // The chat: from what you asked before its first agent of this run.
        var main = BranchAgent(id: BranchRun.chat, parent: nil, name: "Main chat", model: source.model.map(modelName), from: start, to: source.isWorking ? nil : source.finishedAt ?? turn)
        if let transcript {
            if chat == nil || start - Self.gap < chatSince - 1 {
                chatSince = max(1, start - Self.gap)
                chat = AgentLog(path: transcript, isChat: true, since: chatSince)
                _ = chat?.refresh()
            } else if changed?.contains(transcript) ?? true { _ = chat?.refresh() }
            if let h = chat?.history {
                // Your last words at or before the run's start (the hook tells of them a moment before the log does); on a
                // chat that was taken up again they can be a day old.
                if let ask = h.asks.last(where: { $0.at <= start + 5 }) { main.task = ask.text; if start - ask.at < Self.gap { start = min(start, ask.at) } }
                else {
                    if earlier?.before != chatSince { earlier = (chatSince, AgentLog.lastAsk(in: transcript, before: chatSince)?.text) }
                    main.task = earlier?.text
                }
                main.steps = Array(h.steps.drop { $0.at < start })
                main.spends = Array(h.spends.drop { $0.at < start })
                main.last = h.last
                if let model = h.model { main.model = modelName(model) }
                main.resultMore = nil
            }
        }
        // No log to read: the hooks know only the chat's first words, which are this run's when it began with them.
        if chat?.history.last == nil, start - source.startedAt < 60 { main.task = source.firstPrompt.flatMap { AgentText.passage($0, limit: 160) } }
        main.from = start
        main.isPartial = transcript == nil
        agents.append(main)
        if start < toldSince { told = Self.waits(source.id, from: start, to: now); toldSince = start }
        for i in agents.indices { dress(&agents[i], source) }
        return BranchRun(agents, start: start)
    }

    // MARK: Parts

    private func agent(_ f: File, _ h: AgentHistory, _ hook: AgentNow?, isLive: Bool) -> BranchAgent {
        let name = AgentText.note(f.name ?? hook?.description) ?? Self.kind(f.type ?? hook?.type)
        let from = h.from ?? hook?.startedAt ?? f.born
        var a = BranchAgent(id: f.id, parent: f.parent ?? BranchRun.chat, name: name, task: h.task, model: (h.model ?? f.model ?? hook?.model).map(modelName),
                            from: from, to: isLive ? nil : max(from, h.ended ?? hook?.endedAt ?? h.last ?? f.changed),
                            result: h.result, resultMore: h.resultMore, steps: Array(h.steps.drop { $0.at < from }), last: h.last)
        a.spends = Array(h.spends.drop { $0.at < from })
        if !isLive {
            if f.wasStopped || hook?.outcome == .stopped { a.outcome = .stopped } else if hook?.outcome == .failed { a.outcome = .failed }
        }
        return a
    }

    private func partial(_ hook: AgentNow) -> BranchAgent {
        var a = BranchAgent(id: hook.id, parent: BranchRun.chat, name: AgentText.note(hook.description) ?? Self.kind(hook.type), model: hook.model.map(modelName), from: hook.startedAt, to: hook.isRunning ? nil : hook.endedAt)
        a.isPartial = true
        if hook.outcome == .failed { a.outcome = .failed } else if hook.outcome == .stopped { a.outcome = .stopped }
        for (tool, isOver) in [(hook.lastTool, true), (hook.current, false)] {
            guard let tool, tool.since >= hook.startedAt else { continue }
            let words = AgentStepWords.of(tool: tool.name)
            a.steps.append(AgentStep(id: tool.id.isEmpty ? "\(hook.id)-\(tool.since)" : tool.id, at: tool.since, end: isOver ? tool.since : nil, sort: words.sort, doing: words.doing, did: words.did, isAsk: words.isAsk))
        }
        a.steps.sort { $0.at < $1.at }
        return a
    }

    /// "code-finder" is said "Code finder".
    static func kind(_ type: String?) -> String {
        guard let words = type?.split(whereSeparator: { "-_:".contains($0) }).joined(separator: " "), let first = words.first else { return "Helper" }
        return first.uppercased() + words.dropFirst()
    }

    /// Its waits and the commands that run behind it.
    private func dress(_ a: inout BranchAgent, _ source: BranchSource) {
        let key = a.id == BranchRun.chat ? nil : a.id
        // A question in the log that is answered; an open one counts only when the hooks say the chat waits.
        let questions = a.steps.filter { $0.isAsk && $0.end != nil }
        var asks = questions.map { BranchAgent.Ask(text: $0.question ?? "It asked you something", from: $0.at, to: $0.end, answer: BranchAgent.Ask.answer($0.reply)) }
        let seen = asked[a.id] ?? []
        for w in seen + (told[a.id] ?? []).filter({ t in !seen.contains { abs($0.from - t.from) < 5 } }) where (w.to ?? .infinity) >= a.from {
            if questions.contains(where: { ($0.tool == w.tool || w.tool == nil) && w.from > $0.at - 5 && w.from < ($0.end ?? 0) + 1 }) { continue }
            // One prompt can be told of twice: both end with the one answer.
            if let ask = Self.ask(w, a.steps, isOpen: Self.isOpen(w, a.id, source)), !asks.contains(where: { o in o.to.map { abs($0 - (ask.to ?? 0)) < 0.5 } ?? false }) { asks.append(ask) }
        }
        a.asks = asks.sorted { $0.from < $1.from }
        a.works = source.works.filter { $0.agent == key }.map { .init(what: $0.what, from: $0.from, to: $0.to) }
    }

    /// A prompt with what its call's log entry says of the answer. Only a wait that belongs to exactly one call gets a yes
    /// or a no; nil for one that nobody knows the end of.
    private static func ask(_ w: Wait, _ steps: [AgentStep], isOpen: Bool) -> BranchAgent.Ask? {
        let near = w.tool.map { tool in steps.filter { $0.tool == tool && $0.at <= w.from + 2 && ($0.end ?? .infinity) >= w.from && ($0.ran ?? .infinity) >= w.from - 1 } } ?? []
        let step = near.count == 1 ? near[0] : nil
        if isOpen { return .init(text: w.text ?? BranchSource.elsewhere, from: w.from) }
        let text = w.text.flatMap { $0 == BranchSource.elsewhere ? nil : $0 } ?? AgentStepWords.asking(tool: w.tool ?? "", doing: step?.doing)
        guard let to = [w.to, step?.ran, step?.end].compactMap({ $0 }).filter({ $0 >= w.from }).min() else { return nil }
        // While it runs its result is not there yet, but it can only have begun because you let it. Once it is over, its result says.
        return .init(text: text, from: w.from, to: to, answer: BranchAgent.Ask.answer(step.flatMap { $0.end == nil && $0.ran != nil ? .allowed : $0.reply }))
    }

    private static func isOpen(_ w: Wait, _ who: String, _ source: BranchSource) -> Bool { source.asks.contains { ($0.agent ?? BranchRun.chat) == who && $0.since == w.from } }

    private func keepAsks(_ source: BranchSource, _ now: Double) {
        for who in asked.keys { for i in asked[who]!.indices where asked[who]![i].to == nil && !Self.isOpen(asked[who]![i], who, source) { asked[who]![i].to = now } }
        for ask in source.asks {
            let who = ask.agent ?? BranchRun.chat, wait = Wait(tool: ask.tool, text: ask.text, from: ask.since)
            if let i = asked[who]?.firstIndex(where: { $0.from == ask.since }) { asked[who]![i] = wait } else { asked[who, default: []].append(wait) }
        }
    }

    /// What waited for you before this was open, from the hooks' day log: when, and for which tool. It keeps no answers.
    private static func waits(_ chat: String, from: Double, to now: Double) -> [String: [Wait]] {
        let days = Set(stride(from: from, to: now, by: 43_200).map(DayLog.day(of:)) + [DayLog.day(of: now)])
        let events = days.sorted().flatMap { FileManager.default.contents(atPath: DayLog.file(chat, day: $0).path).map(DayLog.parse) ?? [] }
        func same(_ a: DayEvent, _ b: DayEvent) -> Bool { a.agent == b.agent && a.tool == b.tool && a.text == b.text }
        var out: [String: [Wait]] = [:]
        for e in events where e.k == .wait {
            out[e.agent ?? BranchRun.chat, default: []].append(Wait(tool: e.tool, from: e.t, to: events.first { $0.k == .waitEnd && same($0, e) && $0.t >= e.t }?.t))
        }
        return out.mapValues { $0.sorted { $0.from < $1.from } }
    }

    // MARK: The folder

    private func list(_ folder: String) {
        isListed = true
        var found: [String: File] = [:]
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .creationDateKey, .isDirectoryKey]
        guard let all = FileManager.default.enumerator(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: Array(keys)) else { files = [:]; return }
        for case let url as URL in all {
            let name = url.lastPathComponent
            if name == "model-calls" { all.skipDescendants(); continue }
            guard name.hasPrefix("agent-"), name.hasSuffix(".jsonl") else { continue }
            let values = try? url.resourceValues(forKeys: keys), path = url.path
            let changed = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
            var f = files[path] ?? File(path: path, id: String(name.dropFirst(6).dropLast(6)), born: values?.creationDate?.timeIntervalSince1970 ?? changed, changed: changed)
            f.changed = changed
            // The notes beside a log are tiny; they change only when it starts, ends or is sent on.
            if !f.isOver || f.name == nil || Date().timeIntervalSince1970 - changed < 3600,
               let data = FileManager.default.contents(atPath: String(path.dropLast(6)) + ".meta.json"), let meta = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                f.name = meta["description"] as? String; f.type = meta["agentType"] as? String; f.parent = meta["parentAgentId"] as? String; f.model = meta["model"] as? String
                f.isOver = meta["finished"] as? Bool == true; f.wasStopped = meta["stoppedByUser"] as? Bool == true
            }
            found[path] = f
        }
        files = found
        logs = logs.filter { found[$0.key] != nil }
    }
}

/// Tells when anything under a folder is written, by path, within a fifth of a second. Nothing runs while nothing is.
final class FolderWatch {
    private var stream: FSEventStreamRef?
    private let box: Box
    private final class Box { let tell: @Sendable (Set<String>) -> Void; init(_ tell: @escaping @Sendable (Set<String>) -> Void) { self.tell = tell } }

    init(_ paths: [String], tell: @escaping @Sendable (Set<String>) -> Void) {
        box = Box(tell)
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(box).toOpaque(), retain: { p in p.map { UnsafeRawPointer(Unmanaged<Box>.fromOpaque($0).retain().toOpaque()) } },
                                           release: { p in p.map { Unmanaged<Box>.fromOpaque($0).release() } }, copyDescription: nil)
        let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer
        stream = FSEventStreamCreate(nil, { _, info, _, paths, _, _ in
            guard let info, let paths = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] else { return }
            Unmanaged<Box>.fromOpaque(info).takeUnretainedValue().tell(Set(paths))
        }, &context, paths as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.2, FSEventStreamCreateFlags(flags))
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream, DispatchQueue(label: "ai-notch.branches.watch", qos: .userInitiated))
        FSEventStreamStart(stream)
    }

    deinit {
        guard let stream else { return }
        FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream)
    }
}
