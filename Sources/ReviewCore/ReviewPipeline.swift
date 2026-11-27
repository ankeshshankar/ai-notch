import Foundation

// The review as a pipeline: files → one lane per kind of reviewer → the final check → the merge gate, with a
// timeline of every agent and a log of what happened. Everything here is read from the run's own files and
// session files; what they do not record is left out rather than guessed:
// - an agent's start is its session's first line, its end the time its report was written;
// - a finding has no time of its own, so it sits at the time of its reviewer's report;
// - keep and drop have no time of their own, so they sit at the time the final check wrote its files.

/// A finding the final check dropped (`drops.json`).
public struct DroppedFinding: Sendable, Equatable, Identifiable {
    public var id: String
    /// The reviewer's name as the check wrote it ("security", "Security 2").
    public var reviewer: String
    public var path: String?
    public var line: Int?
    public var title: String
    public var reason: String
    /// "disproved", "duplicate", "out-of-scope"… when given.
    public var kind: String?

    public init(id: String, reviewer: String, path: String?, line: Int?, title: String, reason: String, kind: String?) {
        self.id = id; self.reviewer = reviewer; self.path = path; self.line = line; self.title = title; self.reason = reason; self.kind = kind
    }

    /// A list, or an object with a `drops` list; anything else is no drops.
    public static func parse(_ data: Data) -> [DroppedFinding] {
        let object = try? JSONSerialization.jsonObject(with: data)
        let rows = (object as? [[String: Any]]) ?? ((object as? [String: Any])?["drops"] as? [[String: Any]]) ?? []
        return rows.enumerated().compactMap { index, row in
            let title = (row["title"] as? String) ?? (row["finding"] as? String) ?? ""
            let reason = (row["reason"] as? String) ?? (row["why"] as? String) ?? ""
            guard !title.isEmpty || !reason.isEmpty else { return nil }
            return DroppedFinding(id: (row["id"] as? String) ?? "D\(index + 1)", reviewer: (row["reviewer"] as? String) ?? "",
                                  path: row["path"] as? String, line: row["line"] as? Int, title: title.isEmpty ? reason : title,
                                  reason: reason, kind: row["kind"] as? String)
        }
    }
}

/// A finding the final check kept (`comments.json`).
public struct KeptFinding: Sendable, Equatable {
    public var severity: FindingSeverity
    public var path: String?
    public var line: Int?
    public var title: String?

    public static func parse(_ data: Data) -> [KeptFinding] {
        let rows = ((try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]) ?? []
        return rows.map { row in
            let word = (row["severity"] as? String ?? "").uppercased().replacingOccurrences(of: "_", with: "-")
            return KeptFinding(severity: FindingSeverity(tag: word) ?? .nit, path: row["path"] as? String, line: row["line"] as? Int, title: row["title"] as? String)
        }
    }
}

/// Short names: "COR-1" for the first correctness reviewer.
public enum PipelineNames {
    static let prefixes = ["correctness": "COR", "security": "SEC", "data": "DAT", "tests": "TST", "compat": "CMP",
                           "conventions": "CNV", "performance": "PRF", "accessibility": "A11"]

    public static func prefix(_ area: String) -> String {
        if let known = prefixes[area.lowercased()] { return known }
        let letters = area.uppercased().filter(\.isLetter)
        return letters.isEmpty ? "AGT" : String(letters.prefix(3))
    }

    public static func agentID(area: String, chunk: Int) -> String { "\(prefix(area))-\(chunk)" }

    /// The id a free-form reviewer name stands for: "Security 2", "security-2", "SEC-2" → "SEC-2"; "security" → "SEC".
    public static func id(fromReviewer name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return "—" }
        let parts = trimmed.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "_" })
        let word = String(parts.first ?? "")
        let number = parts.dropFirst().first.flatMap { Int($0) }
        let head = word.count == 3 && word == word.uppercased() ? word : prefix(word)
        return number.map { "\(head)-\($0)" } ?? head
    }

    /// "correctness" → "CORRECTNESS".
    public static func laneTitle(_ area: String) -> String { area.uppercased() }

    /// "1 blocking · 3 total", "1 fix", "clean", "2 findings": the line under an agent's name.
    public static func outcome(_ f: ReportedFindings?) -> String {
        guard let f, f.total > 0 else { return "clean" }
        if f.blocking > 0 { return "\(f.blocking) blocking" + (f.total > f.blocking ? " · \(f.total) total" : "") }
        if f.shouldFix > 0 { return "\(f.shouldFix) fix" + (f.total > f.shouldFix ? " · \(f.total) total" : "") }
        return "\(f.total) finding\(f.total == 1 ? "" : "s")"
    }

    /// "should-fix", "blocking": a severity in the log.
    public static func word(_ s: FindingSeverity) -> String {
        switch s { case .blocking: return "blocking"; case .shouldFix: return "should-fix"; case .preExisting: return "pre-existing"; case .nit: return "nit" }
    }

    /// "1 blocking · 2 should fix", or "nothing open".
    public static func counts(_ f: ReportedFindings) -> String {
        var parts: [String] = []
        if f.blocking > 0 { parts.append("\(f.blocking) blocking") }
        if f.shouldFix > 0 { parts.append("\(f.shouldFix) should fix") }
        if f.preExisting > 0 { parts.append("\(f.preExisting) pre-existing") }
        if f.nits > 0 { parts.append("\(f.nits) nit\(f.nits == 1 ? "" : "s")") }
        return parts.isEmpty ? "nothing open" : parts.joined(separator: " · ")
    }

    /// "refund.service.ts:2119".
    public static func spot(_ path: String?, _ line: Int?) -> String {
        guard let path, !path.isEmpty else { return "" }
        let name = path.components(separatedBy: "/").last ?? path
        return line.map { "\(name):\($0)" } ?? name
    }
}

public enum PipelinePhase: String, Sendable, Equatable {
    case waiting, running, done, failed
}

public struct PipelineAgent: Sendable, Equatable, Identifiable {
    public var id: String
    public var area: String
    public var chunk: Int
    public var state: DispatchState
    /// "1 fix · 3 total", "clean", "reading", "waiting", "no report".
    public var outcome: String
    public var worst: FindingSeverity?
    public var filesRead: Int
    public var filesGiven: Int
    public var currentFile: String?
    public var startedAt: Double?
    public var endedAt: Double?
    public var findings: [ReportedFinding]
    public var reads: [LiveRead]

    public var fraction: Double { filesGiven == 0 ? (state == .done ? 1 : 0) : min(1, Double(filesRead) / Double(filesGiven)) }

    /// "3m": how long it ran (to now while it runs); nil without a start.
    public func runTime(now: Double) -> String? {
        guard let start = startedAt else { return nil }
        let end = endedAt ?? (state == .running ? now : nil)
        guard let end else { return nil }
        let minutes = Int(max(0, end - start) / 60)
        return minutes < 1 ? "<1m" : "\(minutes)m"
    }
}

public struct PipelineLane: Sendable, Equatable, Identifiable {
    public var area: String
    public var agents: [PipelineAgent]
    public var id: String { area }
    public var title: String { PipelineNames.laneTitle(area) }
    public var done: Int { agents.filter { $0.state == .done }.count }
    public var phase: PipelinePhase {
        if agents.contains(where: { $0.state == .failed }) { return .failed }
        if !agents.isEmpty && done == agents.count { return .done }
        if agents.contains(where: { $0.state == .running }) { return .running }
        return .waiting
    }
}

public struct PipelineNode: Sendable, Equatable {
    public var phase: PipelinePhase
    public var title: String
    public var detail: String
}

public struct PipelineBar: Sendable, Equatable, Identifiable {
    public var id: String
    public var start: Double
    /// Nil while it runs (it reaches now).
    public var end: Double?
    public var phase: PipelinePhase
    /// Times of the findings (its report's time: a finding has none of its own), with their severity.
    public var dots: [(at: Double, severity: FindingSeverity)]
    public var result: String
    /// The final check's row.
    public var isCheck = false

    public static func == (a: Self, b: Self) -> Bool {
        a.id == b.id && a.start == b.start && a.end == b.end && a.phase == b.phase && a.result == b.result && a.isCheck == b.isCheck
            && a.dots.map(\.at) == b.dots.map(\.at) && a.dots.map(\.severity) == b.dots.map(\.severity)
    }
}

public struct PipelineEvent: Sendable, Equatable, Identifiable {
    public enum Verb: String, Sendable { case start, plan, read, find, done, fail, keep, drop, gate }
    public var id: String
    public var at: Double
    /// "COR-1", "CHK", or "—" for the run itself.
    public var who: String
    public var verb: Verb
    public var text: String
    /// Mono path text (read rows dim it).
    public var isPath = false
}

public struct ReviewPipeline: Sendable, Equatable {
    public var lanes: [PipelineLane] = []
    public var files: PipelineNode
    public var check: PipelineNode
    public var gate: PipelineNode
    public var filesListed = 0
    public var filesRead = 0
    public var groups = 0
    public var agentsDone = 0
    public var agentsTotal = 0
    public var findingsCount = 0
    /// Kept and found, once the final check wrote its files.
    public var kept: (kept: Int, of: Int)?
    public var startedAt: Double?
    public var finishedAt: Double?
    public var bars: [PipelineBar] = []
    /// Newest first.
    public var events: [PipelineEvent] = []
    public var finished: Bool { finishedAt != nil }

    public var agents: [PipelineAgent] { lanes.flatMap(\.agents) }

    public static func == (a: Self, b: Self) -> Bool {
        a.lanes == b.lanes && a.files == b.files && a.check == b.check && a.gate == b.gate && a.filesRead == b.filesRead
            && a.filesListed == b.filesListed && a.agentsDone == b.agentsDone && a.findingsCount == b.findingsCount
            && a.kept?.kept == b.kept?.kept && a.kept?.of == b.kept?.of && a.startedAt == b.startedAt && a.finishedAt == b.finishedAt
            && a.bars == b.bars && a.events == b.events
    }

    /// "12:05": time since the start.
    public static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%02d:%02d", s / 60, s % 60)
    }

    /// The final check's session: the newest non-reviewer subagent that began after the first reviewer did.
    static func checkSpan(_ progress: ReviewProgress) -> LiveSpan? {
        let firstAgent = progress.reviewers.compactMap(\.startedAt).min()
        guard let others = progress.live?.others, let firstAgent else { return nil }
        return others.filter { $0.firstAt > firstAgent }.max { $0.firstAt < $1.firstAt }
    }

    /// The pipeline of `progress`. `since` is the run's start; `finishedAt` set when the run is over (then nothing
    /// is "now"); `stopped` for a run that ended without a result; `title` the words on the log's first row.
    public static func make(progress: ReviewProgress, since: Double?, finishedAt: Double? = nil, stopped: Bool = false,
                            gate decided: MergeGate? = nil, title: String? = nil) -> ReviewPipeline {
        let gateValue = decided ?? progress.gate
        // Agents, in lanes by kind in the usual order.
        var byArea: [String: [PipelineAgent]] = [:]
        var order: [String] = []
        for row in progress.reviewers {
            if byArea[row.area] == nil { order.append(row.area) }
            let mine = progress.reported.filter { $0.area == row.area && $0.chunk == row.chunk }.sorted { $0.severity > $1.severity }
            let outcome: String
            switch row.state {
            case .done: outcome = PipelineNames.outcome(row.findings)
            case .running: outcome = stopped ? "stopped" : row.filesRead > 0 ? "reading" : "starting"
            case .failed: outcome = "no report"
            case .waiting: outcome = "waiting"
            }
            let read = row.state == .done ? max(row.filesRead, min(row.filesReported ?? row.filesGiven, row.filesGiven)) : row.filesRead
            let end: Double? = row.state == .done ? (row.reportAt ?? (row.lastAt > 0 ? row.lastAt : nil)) : row.state == .failed ? (row.lastAt > 0 ? row.lastAt : nil) : nil
            let start = row.startedAt ?? row.reads.first?.at
            byArea[row.area, default: []].append(PipelineAgent(
                id: PipelineNames.agentID(area: row.area, chunk: row.chunk), area: row.area, chunk: row.chunk, state: stopped && row.state == .running ? .failed : row.state,
                outcome: outcome, worst: mine.first?.severity, filesRead: read, filesGiven: row.filesGiven,
                currentFile: row.state == .running ? row.currentFile : nil, startedAt: start, endedAt: end, findings: mine, reads: row.reads))
        }
        func rank(_ area: String) -> Int { ReviewProgress.areaOrder.firstIndex(of: area) ?? ReviewProgress.areaOrder.count }
        order.sort { rank($0) != rank($1) ? rank($0) < rank($1) : $0 < $1 }

        let lanes = order.map { PipelineLane(area: $0, agents: byArea[$0] ?? []) }
        let agents = lanes.flatMap(\.agents)
        let done = agents.filter { $0.state == .done }.count
        let filesRead = progress.fileMap.filter { $0.state != .unread }.count
        let groups = Set(progress.fileMap.map(\.chunk)).count
        let listed = progress.filesTotal

        let filesNode: PipelineNode = listed > 0
            ? PipelineNode(phase: .done, title: "\(listed) listed", detail: "\(filesRead) read · \(groups) group\(groups == 1 ? "" : "s")")
            : PipelineNode(phase: stopped ? .failed : .running, title: "Listing", detail: progress.current?.title.lowercased() ?? "reading the PR")

        let found = progress.reported.count
        let checkNode: PipelineNode
        if let kept = progress.keptCount {
            checkNode = PipelineNode(phase: .done, title: "Kept \(kept) of \(max(found, kept))", detail: "\(progress.drops.count) dropped")
        } else if stopped {
            checkNode = PipelineNode(phase: .failed, title: "Not run", detail: "the run stopped")
        } else if !agents.isEmpty, done == agents.count {
            checkNode = PipelineNode(phase: .running, title: "Checking", detail: "\(found) finding\(found == 1 ? "" : "s")")
        } else {
            let left = agents.count - done
            checkNode = PipelineNode(phase: .waiting, title: "Waiting", detail: agents.isEmpty ? "no reviewers yet" : "\(left) report\(left == 1 ? "" : "s") to go")
        }

        let keptCounts = progress.kept.reduce(into: ReportedFindings()) { sum, k in
            switch k.severity { case .blocking: sum.blocking += 1; case .shouldFix: sum.shouldFix += 1; case .preExisting: sum.preExisting += 1; case .nit: sum.nits += 1 }
        }
        let gateNode: PipelineNode
        if let gateValue {
            gateNode = PipelineNode(phase: gateValue == .ready ? .done : .failed, title: gateValue.shortTitle,
                                    detail: progress.keptCount == nil ? (pipelineWords(progress) ?? "decided") : PipelineNames.counts(keptCounts))
        } else {
            gateNode = PipelineNode(phase: stopped ? .failed : .waiting, title: "Not decided", detail: pipelineWords(progress) ?? "after the check")
        }

        var out = ReviewPipeline(lanes: lanes, files: filesNode, check: checkNode, gate: gateNode)
        out.filesListed = listed
        out.filesRead = filesRead
        out.groups = groups
        out.agentsDone = done
        out.agentsTotal = agents.count
        out.findingsCount = found
        if let kept = progress.keptCount { out.kept = (kept, max(found, kept)) }
        out.startedAt = since ?? progress.live?.mainFirstAt
        out.finishedAt = finishedAt

        // Timeline bars.
        let base = out.startedAt ?? progress.ledgerAt
        for agent in agents where agent.state != .waiting {
            guard let start = agent.startedAt ?? base else { continue }
            let phase: PipelinePhase = agent.state == .done ? .done : agent.state == .failed ? .failed : .running
            let dots = agent.endedAt.map { at in agent.findings.map { (at: at, severity: $0.severity) } } ?? []
            out.bars.append(PipelineBar(id: agent.id, start: start, end: agent.endedAt ?? (finishedAt != nil ? (agent.reads.last?.at ?? start) : nil),
                                        phase: phase, dots: dots, result: agent.state == .done ? agent.outcome : agent.outcome))
        }
        let span = checkSpan(progress)
        let checkEnd = progress.commentsAt ?? progress.gateAt
        let checkStart = span?.firstAt ?? (progress.keptCount != nil ? agents.compactMap(\.endedAt).max() : nil)
        if let checkStart {
            out.bars.append(PipelineBar(id: "CHECK", start: checkStart, end: checkEnd ?? (finishedAt != nil ? span?.lastAt : nil),
                                        phase: checkEnd != nil ? .done : stopped ? .failed : .running, dots: [],
                                        result: progress.keptCount.map { "kept \($0) of \(max(found, $0))" } ?? "checking", isCheck: true))
        }

        // The log, oldest first while built.
        var events: [PipelineEvent] = []
        func add(_ id: String, _ at: Double?, _ who: String, _ verb: PipelineEvent.Verb, _ text: String, path: Bool = false) {
            guard let at, at > 0 else { return }
            events.append(PipelineEvent(id: id, at: at, who: who, verb: verb, text: text, isPath: path))
        }
        add("start", out.startedAt, "—", .start, title ?? "review started")
        if listed > 0 {
            add("plan", progress.ledgerAt, "—", .plan, "\(listed) files → \(groups) group\(groups == 1 ? "" : "s") → \(agents.count) agent\(agents.count == 1 ? "" : "s")")
        }
        for agent in agents {
            for read in agent.reads { add("read-\(agent.id)-\(read.file)", read.at, agent.id, .read, read.file, path: true) }
            if agent.state == .done {
                for (i, f) in agent.findings.enumerated() {
                    add("find-\(agent.id)-\(i)", agent.endedAt, agent.id, .find, "\(PipelineNames.word(f.severity)) \(PipelineNames.spot(f.path, f.line))")
                }
                add("done-\(agent.id)", agent.endedAt, agent.id, .done, CoreFeed.findingsWords(agent.findings.isEmpty ? nil : agent.findings.reduce(into: ReportedFindings()) { sum, f in
                    switch f.severity { case .blocking: sum.blocking += 1; case .shouldFix: sum.shouldFix += 1; case .preExisting: sum.preExisting += 1; case .nit: sum.nits += 1 }
                }))
            } else if agent.state == .failed, let end = agent.endedAt {
                add("fail-\(agent.id)", end, agent.id, .fail, "ended without a report")
            }
        }
        if let checkStart { add("check-start", checkStart, "CHK", .start, "re-checking \(found) finding\(found == 1 ? "" : "s")") }
        for (i, drop) in progress.drops.enumerated() {
            add("drop-\(i)", progress.dropsAt ?? progress.commentsAt, "CHK", .drop, drop.reason.isEmpty ? drop.title : drop.reason)
        }
        for (i, k) in progress.kept.enumerated() {
            add("keep-\(i)", progress.commentsAt, "CHK", .keep, "\(PipelineNames.word(k.severity)) \(PipelineNames.spot(k.path, k.line))".trimmingCharacters(in: .whitespaces))
        }
        if let gateValue {
            add("gate", progress.gateAt ?? finishedAt, "—", .gate, gateValue.rawValue + (progress.keptCount == nil ? "" : " · " + PipelineNames.counts(keptCounts)))
        }
        // Newest first; rows at the same moment keep their order of writing, last written on top.
        out.events = events.enumerated().sorted { a, b in a.element.at != b.element.at ? a.element.at > b.element.at : a.offset > b.offset }.map(\.element)
        return out
    }

    /// "pipeline passed" from what the reading step found; nil when it does not say.
    static func pipelineWords(_ progress: ReviewProgress) -> String? {
        guard let fact = progress.steps.first(where: { $0.id == "reading" })?.fact else { return nil }
        if fact.contains("Pipeline green") { return "pipeline passed" }
        if fact.contains("Pipeline red") { return "pipeline failed" }
        if fact.contains("Pipeline running") { return "pipeline running" }
        return nil
    }
}

/// What the report (`report.md`) says about one spot: its title, the lines under it and the fix.
public struct ReportNote: Sendable, Equatable {
    public var title: String?
    public var lines: [String]
    public var fix: String?

    /// The report's bullet that names `path` (and `line`, when given: an exact line or a range that starts there),
    /// with its indented sub-bullets; nil when the report does not name the spot.
    public static func find(in report: String, path: String, line: Int?) -> ReportNote? {
        let rows = report.components(separatedBy: "\n")
        guard let index = rows.firstIndex(where: { row in
            guard row.hasPrefix("- "), row.contains(path) else { return false }
            guard let line else { return true }
            return row.contains("\(path):\(line)`") || row.contains("\(path):\(line)-") || row.contains("\(path):\(line) ") || row.contains("\(path):\(line)—")
        }) else { return nil }
        let head = rows[index]
        var note = ReportNote(title: nil, lines: [], fix: nil)
        if let open = head.range(of: "**"), let close = head.range(of: "**", range: open.upperBound..<head.endIndex) {
            note.title = String(head[open.upperBound..<close.lowerBound]).trimmingCharacters(in: CharacterSet(charactersIn: " ."))
            let after = head[close.upperBound...].trimmingCharacters(in: .whitespaces)
            if !after.isEmpty { note.lines.append(after) }
        }
        for row in rows[(index + 1)...] {
            guard row.hasPrefix(" ") else { break }
            var text = row.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("- ") { text = String(text.dropFirst(2)) }
            guard !text.isEmpty else { continue }
            if text.lowercased().hasPrefix("fix:") { note.fix = text.dropFirst(4).trimmingCharacters(in: .whitespaces) } else { note.lines.append(text) }
        }
        return note.title == nil && note.lines.isEmpty && note.fix == nil ? nil : note
    }
}
