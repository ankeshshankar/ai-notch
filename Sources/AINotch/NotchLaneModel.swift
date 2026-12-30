import AppKit
import DashCore
import Foundation
import NotchCore

// Words cut at a word, times in plain words, and what an agent is doing now. The last hour comes from a
// `DayHistoryReading`; a chat it does not know yet falls back to the one request its live state describes.

/// Text cut at a word, never inside one.
enum WholeWords {
    static func width(_ text: String, _ font: NSFont) -> CGFloat { ceil((text as NSString).size(withAttributes: [.font: font]).width) }

    /// `text` when it fits, else its first words and "\u{2026}". A single word that is too long is cut at a mark inside it (a
    /// branch or file name); one with no mark ends where the room ends.
    static func fit(_ text: String, width room: CGFloat, font: NSFont) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if width(text, font) <= room { return text }
        func longest(_ breaks: (Character) -> Bool) -> String? {
            var best: String?
            for at in text.indices where breaks(text[at]) && at > text.startIndex {
                let head = text[..<at].trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-_/.")) + "\u{2026}"
                if width(head, font) > room { break }
                best = head
            }
            return best
        }
        if let cut = longest({ $0 == " " }) ?? longest({ "-_/.".contains($0) }) { return cut }
        var head = text
        while !head.isEmpty, width(head + "\u{2026}", font) > room { head.removeLast() }
        return head.isEmpty ? "" : head + "\u{2026}"
    }

    /// `text` when it fits in `count` lines, else that many lines, the last one ending at a word.
    static func lines(_ text: String, _ count: Int, width room: CGFloat, font: NSFont) -> String {
        let text = text.split(whereSeparator: \.isNewline).joined(separator: " "), whole = text as NSString
        let setter = CTTypesetterCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        var at = 0, lines: [String] = []
        for _ in 1..<count {
            let next = CTTypesetterSuggestLineBreak(setter, at, Double(room))
            guard next > 0, at + next < whole.length else { return text }
            lines.append(whole.substring(with: NSRange(location: at, length: next)).trimmingCharacters(in: .whitespaces))
            at += next
        }
        let rest = whole.substring(from: at)
        return width(rest, font) <= room ? text : (lines + [fit(rest, width: room, font: font)]).joined(separator: "\n")
    }
}

/// A length of time in plain words: "under a minute", "24 min", "1 h 5 min".
enum PlainTime {
    static func length(_ seconds: Double) -> String {
        let minutes = Int(max(0, seconds) / 60)
        if minutes < 1 { return "under a minute" }
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60, rest = minutes % 60
        if hours >= 24 { return hours < 48 ? "1 day" : "\(hours / 24) days" }
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }

    static func ago(_ seconds: Double) -> String { seconds < 60 ? "just now" : length(seconds) + " ago" }
}

enum NotchLaneRows {
    static let hour: Double = 3600

    /// The one request a live state describes: the running one, or the one that just ended.
    static func fallback(_ s: SessionState, now: Double) -> [DayRequest] {
        let title = s.sessionTitle ?? ""
        switch s.phase {
        case .working, .waiting:
            let start = s.turnStartedAt ?? s.startedAt
            let waits = s.phase == .waiting ? [DayWait(start: max(start, s.waits?.first?.since ?? s.waitingSince ?? s.updatedAt), reason: s.waitingFor)] : []
            let stepEnd = waits.first?.start
            return [DayRequest(id: "live-\(s.id)", title: title, start: start, steps: [DayStep(id: "live", phrase: nil, start: start, end: stepEnd)], waits: waits)]
        case .idle:
            guard let end = s.isFailed ? (s.failedAt ?? s.finishedAt) : s.finishedAt else { return [] }
            let start = s.lastTurnSeconds.map { end - $0 } ?? min(s.turnStartedAt ?? end, end)
            let outcome: DayOutcome = s.isFailed ? .failed : .finished
            return [DayRequest(id: "live-\(s.id)", title: title, start: start, end: end, outcome: outcome, steps: [DayStep(id: "live", phrase: nil, start: start, end: end, outcome: outcome)])]
        }
    }

    /// The day's requests of one chat with its live state laid over them: a chat the history does not hold gets the
    /// fallback, and one that waits now always shows that it waits.
    static func requests(_ s: SessionState, history: DayLane?, now: Double) -> [DayRequest] {
        guard var kept = history?.requests, !kept.isEmpty else { return fallback(s, now: now) }
        if s.phase == .waiting, let last = kept.indices.last, kept[last].end == nil, !kept[last].waits.contains(where: { $0.end == nil }) {
            kept[last].waits.append(DayWait(start: s.waits?.first?.since ?? s.waitingSince ?? s.updatedAt, reason: s.waitingFor))
        }
        // The live state runs ahead of the history: a new request it has not recorded yet.
        if s.phase != .idle, let last = kept.last, let end = last.end, (s.turnStartedAt ?? 0) > end { kept += fallback(s, now: now) }
        return kept
    }

    /// What an agent does, in a few plain words: the history's phrase for the step it is on, its own to-do line, else the tool's verb.
    static func step(_ s: SessionState, requests: [DayRequest], ask: ApprovalRequest?) -> String {
        if s.phase == .waiting {
            if let ask { return ask.tool == "ExitPlanMode" ? "Has a plan" : ask.allQuestions.isEmpty ? "Waiting for you" : "Has a question" }
            return s.waitingTool == "AskUserQuestion" ? "Has a question" : "Waiting for you"
        }
        if s.isFailed { return "Stopped by an error" }
        if s.phase == .idle { return "Finished" }
        let helpers = s.runningAgents.count
        if let phrase = requests.last?.steps.last(where: { $0.end == nil })?.phrase { return phrase }
        if let doing = s.todos?.first(where: { $0.status == .inProgress })?.activeForm, !doing.isEmpty { return doing }
        if helpers > 0, s.current == nil || ["Task", "Agent"].contains(s.current?.name ?? "") { return helpers == 1 ? "Waiting on 1 helper" : "Waiting on \(helpers) helpers" }
        return StepText.current(of: s)
    }
}
