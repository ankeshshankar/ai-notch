import Foundation

// The engine a review runs on: Claude Code (the default, the three Claude models) or the Cursor agent (any model
// `cursor-agent models` lists). Chosen per review in the split button's menu, with defaults in Setup. No AppKit,
// no network.

public enum ReviewEngine: String, CaseIterable, Codable, Sendable, Identifiable {
    case claude, cursor

    public var id: String { rawValue }
    public var label: String { self == .claude ? "Claude" : "Cursor" }

    public static let defaultsKey = "review.engine"
    public static let cursorModelKey = "review.cursorModel"
    public static let showNoZDRKey = "review.cursorShowNoZDR"

    /// The engine of a record: a record from before the engine picker has none and reads as Claude.
    public static func of(_ raw: String?) -> ReviewEngine { raw.flatMap(ReviewEngine.init(rawValue:)) ?? .claude }
}

/// What one review runs on: an engine and the model id that engine knows.
public struct ReviewPick: Equatable, Sendable {
    public var engine: ReviewEngine
    public var model: String

    public init(engine: ReviewEngine, model: String) { self.engine = engine; self.model = model }

    public init(_ claude: ReviewModel) { self.init(engine: .claude, model: claude.rawValue) }

    /// An explicit pick, else the pull request's last one, else the default from Setup.
    public static func resolve(picked: ReviewPick?, last: ReviewPick?, fallback: ReviewPick) -> ReviewPick { picked ?? last ?? fallback }

    /// The Setup defaults: the engine, and for each engine its model. A Cursor default that is not (or no longer) listed
    /// falls back to the list's own default.
    public static func loadDefault(_ defaults: UserDefaults = .standard, cursor: [CursorModel] = CursorModelCache.load()?.models ?? []) -> ReviewPick {
        let engine = ReviewEngine.of(defaults.string(forKey: ReviewEngine.defaultsKey))
        switch engine {
        case .claude: return ReviewPick(ReviewModel.loadDefault(defaults))
        case .cursor:
            let showAll = defaults.bool(forKey: ReviewEngine.showNoZDRKey)
            let saved = defaults.string(forKey: ReviewEngine.cursorModelKey)
            return ReviewPick(engine: .cursor, model: CursorModels.defaultID(cursor, showNoZDR: showAll, saved: saved) ?? saved ?? CursorModels.preferredDefault)
        }
    }
}

extension ReviewRecord {
    public var reviewEngine: ReviewEngine { ReviewEngine.of(engine) }

    /// What this run was asked for (old records: Claude on Opus).
    public var pick: ReviewPick {
        reviewEngine == .cursor ? ReviewPick(engine: .cursor, model: model ?? CursorModels.preferredDefault) : ReviewPick(reviewModel)
    }
}

extension ReviewLedger {
    /// The engine and model of the pull request's newest record: what a re-review or follow-up reuses.
    public func lastPick(_ key: String) -> ReviewPick? { latest(key)?.pick }
}

// MARK: Cursor's models

public struct CursorModel: Codable, Sendable, Equatable, Identifiable, Hashable {
    public var id: String
    public var name: String
    /// False for a model Cursor lists as "NO ZDR": no zero data retention.
    public var zdr: Bool

    public init(id: String, name: String, zdr: Bool = true) { self.id = id; self.name = name; self.zdr = zdr }
}

public enum CursorModels {
    /// The model a Cursor review starts on, when it is listed.
    public static let preferredDefault = "claude-opus-5-thinking-high"

    /// The short top of the menu (the rest is behind "More…"): the ones a review is likely to want, in this order.
    public static let curated = ["claude-opus-5-thinking-high", "claude-opus-5-5-high", "claude-sonnet-5-thinking-high",
                                 "gpt-5.6-sol-high", "grok-4.7-high", "composer-2.5"]

    /// The output of `cursor-agent models`: "id - Name" per line, after a heading; "(default)", "(current)" and "(NO ZDR)" are
    /// notes on a name, not part of it. Anything that is not a model line (heading, blank, a colour code) is skipped.
    public static func parse(_ text: String) -> [CursorModel] {
        var out: [CursorModel] = []
        var seen = Set<String>()
        for raw in text.components(separatedBy: .newlines) {
            let line = stripANSI(raw).replacingOccurrences(of: "\u{200B}", with: "").trimmingCharacters(in: .whitespaces)
            guard let range = line.range(of: " - ") else { continue }
            let id = String(line[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            guard isID(id), seen.insert(id).inserted else { continue }
            var name = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            let zdr = !name.localizedCaseInsensitiveContains("NO ZDR")
            for note in ["(NO ZDR)", "(default)", "(current)"] { name = name.replacingOccurrences(of: note, with: "", options: .caseInsensitive) }
            name = name.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
            out.append(CursorModel(id: id, name: name.isEmpty ? id : name, zdr: zdr))
        }
        return out
    }

    private static func isID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 80 && id.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "-_.:".unicodeScalars.contains($0)) }
    }

    private static func stripANSI(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{1B}\\[[0-9;]*[A-Za-z]", with: "", options: .regularExpression)
    }

    /// The models a menu shows: the ones with zero data retention, unless Setup says to show the others too.
    public static func visible(_ models: [CursorModel], showNoZDR: Bool) -> [CursorModel] { showNoZDR ? models : models.filter(\.zdr) }

    /// The short list and the rest, among the visible models; `auto` stays in the rest.
    public static func split(_ models: [CursorModel], showNoZDR: Bool) -> (top: [CursorModel], more: [CursorModel]) {
        let shown = visible(models, showNoZDR: showNoZDR)
        let top = curated.compactMap { id in shown.first { $0.id == id } }
        let ids = Set(top.map(\.id))
        return (top, shown.filter { !ids.contains($0.id) })
    }

    /// The default model: the saved one while it is still listed and visible, else `claude-opus-5-thinking-high` when listed,
    /// else the first model with zero data retention. Nil with no list.
    public static func defaultID(_ models: [CursorModel], showNoZDR: Bool, saved: String? = nil) -> String? {
        let shown = visible(models, showNoZDR: showNoZDR)
        if let saved, shown.contains(where: { $0.id == saved }) { return saved }
        if let preferred = shown.first(where: { $0.id == preferredDefault }) { return preferred.id }
        return shown.first?.id
    }

    /// A model id in words: the list's own name, else the id.
    public static func displayName(_ id: String, in models: [CursorModel]) -> String { models.first { $0.id == id }?.name ?? id }
}

/// `cursor-agent models`, kept in a file so the menu opens at once and a refresh runs in the background.
public struct CursorModelCache: Codable, Sendable, Equatable {
    public var fetchedAt: Double
    public var models: [CursorModel]

    public init(fetchedAt: Double, models: [CursorModel]) { self.fetchedAt = fetchedAt; self.models = models }

    public static var url: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/AINotch/cursor-models.json")
    }

    public static func load(from url: URL = CursorModelCache.url) -> CursorModelCache? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(CursorModelCache.self, from: data)
    }

    public func save(to url: URL = CursorModelCache.url) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(self) { try? data.write(to: url, options: .atomic) }
    }

    /// Older than a day: refreshed on open.
    public func isStale(now: Double = Date().timeIntervalSince1970) -> Bool { now - fetchedAt > 86_400 }
}
