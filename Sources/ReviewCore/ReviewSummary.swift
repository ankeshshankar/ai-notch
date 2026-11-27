import Foundation

// What a finished review adds up to, for the band above its comment cards and the ring on a sidebar row. Pure: the
// counts come from the review folder's reports (`ReviewProgress`), the cards and the record; nothing is invented.
// A card is tied to a reviewer kind by matching its file and line to a finding in a report; a card no report
// matches belongs to no kind and shows only under "All".

public struct ReviewSummary: Sendable, Equatable {
    public struct Kind: Sendable, Equatable {
        public var area: String
        public var name: String
        /// Comments of this kind.
        public var cards: Int
    }

    public var gate: MergeGate?
    public var filesRead: Int
    public var filesTotal: Int
    public var reviewers: Int
    /// Findings the reviewers wrote, and the comments the final check kept.
    public var raised: Int
    public var kept: Int
    public var seconds: Double?
    public var kinds: [Kind]
    /// Card id -> reviewer kind (`area`).
    public var cardKinds: [String: String]

    public static func make(progress: ReviewProgress, gate: MergeGate?, cards: [SuggestedComment], seconds: Double?) -> ReviewSummary {
        var tied: [String: String] = [:]
        for card in cards {
            guard let path = card.path else { continue }
            let same = progress.reported.filter { $0.path == path }
            let exact = same.filter { $0.line == card.line }
            let pool = exact.isEmpty ? same : exact
            let areas = Set(pool.map(\.area))
            // A line two kinds both reported counts for the worse finding's kind; no line match and several kinds: none.
            if areas.count == 1, let area = areas.first { tied[card.id] = area }
            else if !exact.isEmpty, let worst = exact.max(by: { $0.severity < $1.severity }) { tied[card.id] = worst.area }
        }
        var kinds: [Kind] = []
        let order = ReviewProgress.areaOrder
        for area in Set(tied.values).sorted(by: { (order.firstIndex(of: $0) ?? 99, $0) < (order.firstIndex(of: $1) ?? 99, $1) }) {
            kinds.append(Kind(area: area, name: area.prefix(1).uppercased() + area.dropFirst(), cards: tied.values.filter { $0 == area }.count))
        }
        return ReviewSummary(gate: gate ?? progress.gate, filesRead: progress.filesReported, filesTotal: progress.fileMap.count,
                             reviewers: progress.reviewers.count, raised: progress.reported.count, kept: cards.count,
                             seconds: seconds, kinds: kinds, cardKinds: tied)
    }

    /// Whether `card` shows under the chip for `area` (nil is "All").
    public func shows(_ cardID: String, area: String?) -> Bool { area == nil || cardKinds[cardID] == area }

    /// "24m", "1h 05m".
    public var timeText: String? {
        guard let seconds, seconds >= 1 else { return nil }
        let s = Int(seconds)
        return s < 60 ? "\(s)s" : s < 3600 ? "\(s / 60)m" : "\(s / 3600)h \(String(format: "%02d", s % 3600 / 60))m"
    }

    /// The one-line reason under the verdict.
    public static func reason(gate: MergeGate, first: String?, kept: Int) -> String {
        if let first, !first.isEmpty { return first }
        switch gate {
        case .ready: return "Nothing blocking was found."
        case .notReady: return "\(kept) comment\(kept == 1 ? "" : "s") to post."
        case .needsLook: return "A person should look before merging."
        }
    }
}

/// The small ring on a pull request's row in the list.
public enum ReviewRing: Sendable, Equatable {
    /// Not reviewed (or no result): a dashed grey ring.
    case none
    /// A review under way: an arc of `fraction` of the reviewers' reports in.
    case reviewing(Double)
    /// A finished review in its verdict's colour; amber when commits came after it.
    case done(MergeGate, newCommits: Bool)

    public enum Tone: Sendable, Equatable { case grey, working, green, red, amber }

    public var tone: Tone {
        switch self {
        case .none: return .grey
        case .reviewing: return .working
        case .done(let gate, let newer):
            if newer { return .amber }
            return gate == .ready ? .green : gate == .notReady ? .red : .amber
        }
    }

    public static func of(record: ReviewRecord?, fraction: Double?, outdated: Bool) -> ReviewRing {
        guard let record else { return .none }
        switch record.phase {
        case .queued: return .reviewing(0)
        case .reviewing: return .reviewing(min(1, max(0, fraction ?? 0)))
        case .failed, .cancelled: return .none
        case .done:
            let gate = record.mergeGate?.gate ?? (record.verdict == .approve ? MergeGate.ready : .notReady)
            return .done(gate, newCommits: outdated)
        }
    }
}
