import Foundation
import Synchronization

/// A model as people write it, from the id a tool gives: `gpt-6-luna-low` is "GPT-6 Luna low", `composer-2.5-fast` "Composer
/// 2.5 fast", `claude-4.6-opus-high-thinking` "Opus 4.6 high thinking". How hard it thinks stays in the name: it is a part of
/// what a use costs. A name that is not known is spelled out by the same rule and never left out.
public enum ModelNames {
    /// `isCursor`: its "default" is what Cursor calls Auto. A name is worked out once: the Usage page asks for the same few for
    /// every row of a year.
    public static func name(_ id: String, isCursor: Bool = false) -> String {
        if let known = names.withLock({ $0[isCursor]?[id] }) { return known }
        let name = spell(id, isCursor: isCursor)
        names.withLock { $0[isCursor, default: [:]][id] = name }
        return name
    }
    private static let names = Mutex<[Bool: [String: String]]>([:])
    /// How many are known: a name that is asked for again adds none.
    static var known: Int { names.withLock { $0.values.reduce(0) { $0 + $1.count } } }

    private static func spell(_ id: String, isCursor: Bool) -> String {
        var text = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text != "<synthetic>", text.lowercased() != "unknown" else { return "Model not given" }
        if ["default", "auto"].contains(text.lowercased()) { return isCursor ? "Auto" : "Default model" }
        // "anthropic/claude-opus-5-5", "us.anthropic.claude-opus-5-5-20260801-v1:0", "claude-opus-5-5[1m]".
        var end = ""
        if let bracket = text.firstIndex(of: "[") {
            if text[bracket...].lowercased().contains("1m") { end = " \u{00B7} 1M" }
            text = String(text[..<bracket])
        }
        if let slash = text.lastIndex(of: "/"), text.index(after: slash) < text.endIndex { text = String(text[text.index(after: slash)...]) }
        if let claude = text.range(of: "claude", options: .caseInsensitive) { text = String(text[claude.lowerBound...]) }
        var parts = text.split(whereSeparator: { "-_: ".contains($0) }).map(String.init)
        parts = undated(parts)
        // Whose model it is, before its name.
        if parts.count > 1, let first = parts.first?.lowercased(), ["cursor", "openai", "google", "xai", "moonshot", "anthropic"].contains(first) { parts.removeFirst() }
        if parts.count > 1, parts.last?.lowercased() == "default" { parts.removeLast() }
        guard !parts.isEmpty else { return id }

        let family = parts.first { families.contains($0.lowercased()) }?.lowercased()
        var words: [String] = [], numbers: [String] = [], effort: String?, manner: [String] = []
        func close() { if !numbers.isEmpty { words.append(numbers.joined(separator: ".")); numbers = [] } }
        for (i, part) in parts.enumerated() {
            let low = part.lowercased()
            if i > 0, let e = efforts[low], low != "max" || family != nil { effort = e; continue }
            if i > 0, manners.contains(low) { if !manner.contains(low) { manner.append(low) }; continue }
            if family != nil, low == "claude" || low == family { continue }
            // Bedrock's "v1:0" after the name.
            if family != nil, low.wholeMatch(of: #/v\d+|0/#) != nil { continue }
            if part.allSatisfy({ $0.isNumber || $0 == "." }) { numbers.append(part); continue }
            close()
            words.append(word(part))
        }
        close()
        if let family { words.insert(word(family), at: 0) }
        // "GPT-6", "GLM-4.6".
        if words.count > 1, ["GPT", "GLM"].contains(words[0]) { words.replaceSubrange(0...1, with: [words[0] + "-" + words[1]]) }
        return (words + [effort].compactMap { $0 } + manner.sorted { (manners.firstIndex(of: $0) ?? 0) < (manners.firstIndex(of: $1) ?? 0) }).joined(separator: " ") + end
    }

    /// Claude's, whose version may stand before or after the name.
    private static let families: Set<String> = ["opus", "sonnet", "haiku", "fable"]
    private static let efforts = ["minimal": "minimal", "low": "low", "medium": "medium", "high": "high", "xhigh": "extra high", "max": "max"]
    /// In the order they are said.
    private static let manners = ["thinking", "fast", "preview"]
    private static let spelled = ["gpt": "GPT", "glm": "GLM", "oss": "OSS", "deepseek": "DeepSeek", "ai": "AI", "swe": "SWE", "mini": "mini", "nano": "nano", "minimax": "MiniMax"]

    private static func word(_ part: String) -> String {
        if let known = spelled[part.lowercased()] { return known }
        // Somebody chose its capitals; "o3" and "4o" are written small.
        if part != part.lowercased() || part.wholeMatch(of: #/o\d.*|\d+o/#) != nil { return part }
        // "480b", "a35b": how large it is.
        if part.wholeMatch(of: #/[a-z]?\d+b/#) != nil { return part.uppercased() }
        return part.prefix(1).uppercased() + part.dropFirst()
    }

    /// Without the day it is from: "20251001", or "2025", "08", "07".
    private static func undated(_ parts: [String]) -> [String] {
        var out: [String] = [], i = 0
        while i < parts.count {
            let p = parts[i]
            if p.count == 8, p.hasPrefix("20"), Int(p) != nil { i += 1; continue }
            if i > 0, i + 2 < parts.count, p.count == 4, p.hasPrefix("20"), parts[i + 1].count == 2, parts[i + 2].count == 2, Int(p + parts[i + 1] + parts[i + 2]) != nil { i += 3; continue }
            out.append(p); i += 1
        }
        return out
    }
}
