import Foundation

// The activity section of the live review view as lanes: one row per agent at work (the lead first, then the working
// reviewers in tile order, then the final check when it runs as its own agent), each with its newest step in words,
// its own bars of steps over the last five minutes, and its step count. Below them, who has finished and who has not
// started. Everything here is a function of what the session files said and of the clock the caller passes in.

/// Which agent a lane is: one colour each in the view.
public enum LaneKind: String, Sendable, CaseIterable {
    case lead, correctness, security, data, tests, compat, conventions, finalCheck, other

    public init(area: String) { self = LaneKind(rawValue: area).flatMap { [.lead, .finalCheck].contains($0) ? nil : $0 } ?? .other }
}

public enum LaneRules {
    /// A lane with no step for this long is quiet: it says so and stops its pulse.
    public static let quietAfter: Double = 60
    /// Lanes shown before the rest fold into a "+N more working" row.
    public static let maxLanes = 6
}

public struct ReviewLane: Sendable, Equatable, Identifiable {
    public var id: String
    public var kind: LaneKind
    public var title: String
    public var action: LiveAction?
    /// Words that stand in for the action: "Waiting for 5 reviewers", "Finished, closing".
    public var note: String?
    public var steps: Int
    public var lastAt: Double
    public var times: [Double]
    /// Its session is open: it has not ended its turn.
    public var working: Bool
    /// The lead while others work: it waits on them, which is not quiet.
    public var waitingOnOthers = false

    public init(id: String, kind: LaneKind, title: String, action: LiveAction? = nil, note: String? = nil, steps: Int = 0,
                lastAt: Double = 0, times: [Double] = [], working: Bool = true, waitingOnOthers: Bool = false) {
        self.id = id; self.kind = kind; self.title = title; self.action = action; self.note = note; self.steps = steps
        self.lastAt = lastAt; self.times = times; self.working = working; self.waitingOnOthers = waitingOnOthers
    }

    /// Seconds since its newest step, once that is a minute or more and it is not waiting on others; nil otherwise.
    public func quietFor(now: Double) -> Int? {
        guard working, !waitingOnOthers, lastAt > 0 else { return nil }
        let gap = now - lastAt
        return gap >= LaneRules.quietAfter ? Int(gap) : nil
    }

    /// Its dot pulses: working and not quiet.
    public func pulses(now: Double) -> Bool { working && quietFor(now: now) == nil }

    /// The action line, at most `budget` characters.
    public func line(budget: Int, paths: Set<String>) -> String { note.map { LaneText.middle($0, max: budget) } ?? LaneText.line(action, budget: budget, paths: paths) }
}

/// A reviewer that has finished: clean, with findings, or without a report.
public struct LaneDone: Sendable, Equatable {
    public var title: String
    public var kind: LaneKind
    public var findings: Int
    public var failed: Bool

    public var result: String { failed ? "no report" : findings == 0 ? "clean" : "\(findings) finding\(findings == 1 ? "" : "s")" }
}

public struct ReviewLaneBoard: Sendable, Equatable {
    public enum Phase: Sendable, Equatable { case gather, reviewers, finalCheck, closing, followUp, replies, stopped }

    public var phase: Phase
    public var lanes: [ReviewLane]
    /// Working agents past the cap, for the "+N more working" row.
    public var more: [ReviewLane]
    public var done: [LaneDone]
    public var waiting: [String]
    /// Reviewers that never started before the final check did.
    public var skipped: [String] = []
    /// Reviewers that ran (or run) of all dispatched, for "9 of 10 ran".
    public var ran = 0, total = 0
    /// Tool calls of every session in the last five minutes.
    public var stepsInWindow: Int
    public var reviewersWorking: Int
    public var finalWorking: Bool
    /// The ledger's paths, so a full path in an action shortens to the one the PR shows.
    public var paths: Set<String>

    /// Nil without a readable session file: the view then has no lanes to show.
    public static func make(_ p: ReviewProgress, now: Double, stopped: Bool = false, maxLanes: Int = LaneRules.maxLanes) -> ReviewLaneBoard? {
        guard let live = p.live, live.found else { return nil }
        let tiles = p.tiles
        var reviewers: [ReviewLane] = []
        for row in tiles where row.state == .running {
            reviewers.append(ReviewLane(id: "r-\(row.area)-\(row.chunk)", kind: LaneKind(area: row.area), title: row.shortTitle, action: row.action,
                                        steps: row.steps, lastAt: row.lastAt, times: row.stepTimes, working: true))
        }
        var final: ReviewLane?
        if let agent = live.finalCheck, !agent.ended {
            final = ReviewLane(id: "final", kind: .finalCheck, title: "Final check", action: agent.action, steps: agent.steps,
                               lastAt: agent.lastAt, times: agent.times, working: true)
        }
        let closing = p.gateWritten && live.mainEnded
        let phase: Phase
        if stopped { phase = .stopped }
        else if p.kind == .followUp { phase = .followUp }
        else if p.kind == .replies { phase = .replies }
        else if closing { phase = .closing }
        else {
            switch p.current?.id {
            case "reading", "listing": phase = .gather
            case "reviewers": phase = .reviewers
            default: phase = .finalCheck
            }
        }
        var lead = ReviewLane(id: "lead", kind: .lead, title: "Lead", action: live.mainAction, steps: live.mainSteps,
                              lastAt: live.mainLastAt ?? 0, times: live.mainTimes, working: !live.mainEnded)
        if closing { lead.note = "Finished, closing" }
        else if lead.working, !reviewers.isEmpty || final != nil, lead.lastAt > 0, now - lead.lastAt >= LaneRules.quietAfter {
            lead.waitingOnOthers = true
            lead.note = final != nil ? "Waiting for the final check" : "Waiting for \(reviewers.count) reviewer\(reviewers.count == 1 ? "" : "s")"
        } else if live.mainAction == nil { lead.note = lead.working ? "Starting" : "Done" }
        let all = [lead] + reviewers + (final.map { [$0] } ?? [])
        let cap = max(1, maxLanes)
        var done: [LaneDone] = [], waiting: [String] = [], skipped: [String] = []
        for row in tiles {
            switch row.state {
            case .done: done.append(LaneDone(title: row.shortTitle, kind: LaneKind(area: row.area), findings: row.findings?.total ?? 0, failed: false))
            case .failed: done.append(LaneDone(title: row.shortTitle, kind: LaneKind(area: row.area), findings: 0, failed: true))
            case .waiting: waiting.append(row.shortTitle)
            case .skipped: skipped.append(row.shortTitle)
            case .running: break
            }
        }
        var board = ReviewLaneBoard(phase: phase, lanes: Array(all.prefix(cap)), more: Array(all.dropFirst(cap)), done: done, waiting: waiting,
                               stepsInWindow: live.stepTimes.filter { $0 <= now && $0 > now - LaneBuckets.window }.count,
                               reviewersWorking: reviewers.count, finalWorking: final != nil, paths: Set(p.fileMap.map(\.path)))
        board.skipped = skipped
        board.total = tiles.count
        board.ran = tiles.count - skipped.count
        return board
    }

    /// The header's words, one name for every agent at work: "The final check and the lead are working",
    /// "3 reviewers and the lead are working".
    public var headline: String {
        let leadWorking = lanes.first?.kind == .lead && lanes.first?.working == true
        switch phase {
        case .stopped: return "Stopped"
        case .closing: return "Finished, closing"
        case .gather: return "The lead is reading the PR"
        case .followUp: return "The lead is checking the new commits"
        case .replies: return "The lead is reading the replies"
        case .reviewers, .finalCheck:
            var who: [String] = []
            if reviewersWorking > 0 { who.append("\(reviewersWorking) reviewer\(reviewersWorking == 1 ? "" : "s")") }
            if finalWorking { who.append("the final check") }
            if leadWorking { who.append("the lead") }
            if who.isEmpty { return phase == .finalCheck ? "The lead is running the final check" : "Waiting for the next step" }
            if who == ["the lead"], phase == .finalCheck { return "The lead is running the final check" }
            let names = who.count == 1 ? who[0] : who.dropLast().joined(separator: ", ") + " and " + who[who.count - 1]
            let verb = who.count == 1 && who[0] != "\(reviewersWorking) reviewers" ? "is" : "are"
            let text = names + " \(verb) working"
            return text.prefix(1).uppercased() + text.dropFirst()
        }
    }
}

/// One lane's steps in ten-second slices over the last five minutes, the slices fixed to the clock so the bars
/// scroll left as time passes instead of jumping between slices.
public struct LaneBuckets: Sendable, Equatable {
    public static let window: Double = 300
    public static let bucket: Double = 10
    /// Oldest first; the last is the slice `now` is in, still filling.
    public var counts: [Int]
    /// How far `now` is into the newest slice, 0 to 1: how much of the newest bar has slid in.
    public var phase: Double

    public var peak: Int { counts.max() ?? 0 }
    public var total: Int { counts.reduce(0, +) }

    /// Space per bar in points: the strip's width decides how many slices the five minutes are cut into.
    public static let pitch: Double = 14
    public static let minSlices = 20, maxSlices = 40
    /// The busiest slice is never scaled below this many steps, so a lone step is not a full-height spike.
    public static let scaleFloor = 3

    /// How many bars fill a strip `width` points wide.
    public static func slices(width: Double) -> Int {
        guard width.isFinite, width > 0 else { return minSlices }
        return min(maxSlices, max(minSlices, Int(width / pitch)))
    }

    /// Five minutes cut into `slices` clock-fixed slices.
    public static func make(_ times: [Double], now: Double, slices: Int) -> LaneBuckets {
        make(times, now: now, window: window, bucket: window / Double(max(1, slices)))
    }

    /// The count a full-height bar stands for: this lane's busiest slice in view, at least `scaleFloor`.
    public var scaleTop: Int { max(peak, Self.scaleFloor) }

    /// A bar's height as a share of the strip, 0 to 1, on a square-root curve so one or two steps still show clearly.
    public static func level(_ count: Int, top: Int) -> Double {
        guard count > 0 else { return 0 }
        let t = max(1, top)
        return (Double(min(count, t)) / Double(t)).squareRoot()
    }

    public static func make(_ times: [Double], now: Double, window: Double = Self.window, bucket: Double = Self.bucket) -> LaneBuckets {
        let n = max(1, Int((window / bucket).rounded()))
        let newest = (now / bucket).rounded(.down)
        var counts = [Int](repeating: 0, count: n)
        for t in times where t <= now {
            let back = Int(newest - (t / bucket).rounded(.down))
            if back >= 0 && back < n { counts[n - 1 - back] += 1 }
        }
        return LaneBuckets(counts: counts, phase: min(1, max(0, (now - newest * bucket) / bucket)))
    }

    /// The left edge of bar `index` in a strip `width` wide, where the right edge is now; bars left of 0 are clipped.
    public static func x(index: Int, count: Int, width: Double, phase: Double) -> Double {
        let step = width / Double(max(1, count - 1))
        return width - Double(count - 1 - index) * step - phase * step
    }
}

/// Words for a lane: paths shortened in the middle, the action line, "quiet for 3m".
public enum LaneText {
    /// The middle of `text` replaced by "…" so it fits `max` characters.
    public static func middle(_ text: String, max: Int) -> String {
        guard text.count > max else { return text }
        guard max > 1 else { return max == 1 ? "…" : "" }
        let keep = max - 1, head = keep / 2
        return String(text.prefix(head)) + "…" + String(text.suffix(keep - head))
    }

    /// "src/…/media/delete.ts": the first folder and as many trailing parts as fit; the file name cut in the middle last.
    public static func path(_ path: String, max: Int) -> String {
        guard path.count > max else { return path }
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count >= 3, let file = parts.last else { return middle(path, max: max) }
        var tail = [file]
        var best = parts[0] + "/…/" + file
        guard best.count <= max else { return middle(file, max: max) }
        for part in parts.dropFirst().dropLast().reversed() {
            let candidate = parts[0] + "/…/" + ([part] + tail).joined(separator: "/")
            if candidate.count > max { break }
            tail.insert(part, at: 0)
            best = candidate
        }
        return best
    }

    /// The path the PR knows a full path by: the ledger's own when it lists it, else its last three parts.
    public static func relative(_ full: String, paths: Set<String>) -> String {
        if let known = ReviewProgress.ledgerPath(full, in: paths) { return known }
        return full.split(separator: "/").suffix(3).joined(separator: "/")
    }

    /// "Reading src/…/delete.ts", "Searching for "x"", "Running git diff", at most `budget` characters.
    public static func line(_ action: LiveAction?, budget: Int, paths: Set<String>) -> String {
        guard let action else { return "Working" }
        let text: String
        switch action.verb {
        case .read: text = action.object.map { "Reading " + path(relative($0, paths: paths), max: budget - 8) } ?? "Reading a file"
        case .search: text = action.object.map { "Searching for \"" + middle($0, max: budget - 16) + "\"" } ?? "Searching"
        case .run: text = "Running " + (action.object ?? "a command")
        case .write:
            if let file = action.object, !(file.components(separatedBy: "/").last ?? "").hasPrefix("lens-") {
                text = "Writing " + path(relative(file, paths: paths), max: budget - 8)
            } else { text = "Writing the report" }
        case .start: text = "Starting a reviewer"
        case .other: text = (action.object ?? "working").prefix(1).uppercased() + (action.object ?? "working").dropFirst()
        }
        return middle(text, max: budget)
    }

    /// "quiet for 3m", "quiet for 1h 5m".
    public static func quiet(_ seconds: Int) -> String {
        seconds >= 3600 ? "quiet for \(seconds / 3600)h \(seconds % 3600 / 60)m" : "quiet for \(max(1, seconds / 60))m"
    }
}
