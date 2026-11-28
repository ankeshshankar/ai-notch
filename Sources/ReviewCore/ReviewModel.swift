import Foundation

// The model a review runs on, chosen per review (the split button's menu) with a default in Setup.
// No AppKit, no network.
//
// What it controls, measured with a throwaway `claude -p` run (claude 2.1.332): `--model` sets the lead
// session only. A subagent keeps the model in its own front matter (or the skill's per-call `model`), and
// `CLAUDE_CODE_SUBAGENT_MODEL` alone does not change that. With `CLAUDE_CODE_SUBAGENT_MODEL_FORCE=1` as well,
// every subagent (front matter and per-call model) runs on that model. So Sonnet and Fable run the lead, the
// reviewers and the final check on the pick; Opus (the default) sets nothing and leaves each subagent on its own model.

public enum ReviewModel: String, CaseIterable, Codable, Sendable, Identifiable {
    case opus = "claude-opus-5-5"
    case sonnet = "claude-sonnet-5-5"
    case fable = "claude-fable-5-2"

    public var id: String { rawValue }

    public static let standard: ReviewModel = .opus
    public static let defaultsKey = "review.model"

    public var label: String {
        switch self {
        case .opus: return "Opus 5.5"
        case .sonnet: return "Sonnet 5.5"
        case .fable: return "Fable 5.2"
        }
    }

    /// Whether the pick is also forced onto the subagents (Opus leaves them on their own model: today's behaviour).
    public var forcesSubagents: Bool { self != .opus }

    public var detail: String {
        forcesSubagents
            ? "The lead, the reviewers and the final check all run on \(label)."
            : "The lead runs on Opus 5.5. Each reviewer and the final check keep their own set model (the final check may use Fable on a risky pull request)."
    }

    /// For the tooltip of the picker and of the setting.
    public static let explanation = "Opus 5.5 sets the lead only: the reviewers and the final check keep the model each one is set to. Sonnet 5.5 and Fable 5.2 run the lead, the reviewers and the final check on that model."

    /// The model of a record: a record from before the picker has none and reads as Opus.
    public static func of(id: String?) -> ReviewModel { id.flatMap(ReviewModel.init(rawValue:)) ?? .opus }

    /// An explicit pick, else the pull request's last model, else the default from Setup.
    public static func resolve(picked: ReviewModel?, last: ReviewModel?, fallback: ReviewModel) -> ReviewModel { picked ?? last ?? fallback }

    public static let subagentKeys = ["CLAUDE_CODE_SUBAGENT_MODEL", "CLAUDE_CODE_SUBAGENT_MODEL_FORCE"]

    /// The child's environment for a run on this model: the notch's own settings, whatever the shell had. `nil` = a run that
    /// is not a review pass (a read of replies on Haiku): the subagent variables are removed.
    public static func apply(_ model: ReviewModel?, to env: inout [String: String]) {
        for key in subagentKeys { env[key] = nil }
        guard let model, model.forcesSubagents else { return }
        env["CLAUDE_CODE_SUBAGENT_MODEL"] = model.rawValue
        env["CLAUDE_CODE_SUBAGENT_MODEL_FORCE"] = "1"
    }

    public static func loadDefault(_ defaults: UserDefaults = .standard) -> ReviewModel { of(id: defaults.string(forKey: defaultsKey)) }
    public static func saveDefault(_ model: ReviewModel, _ defaults: UserDefaults = .standard) { defaults.set(model.rawValue, forKey: defaultsKey) }
}

extension ReviewRecord {
    /// The model this run was asked for (old records: Opus).
    public var reviewModel: ReviewModel { ReviewModel.of(id: model) }
}

extension ReviewLedger {
    /// The model of the pull request's newest record: what a re-review or follow-up reuses.
    public func lastModel(_ key: String) -> ReviewModel? { latest(key)?.reviewModel }
}
