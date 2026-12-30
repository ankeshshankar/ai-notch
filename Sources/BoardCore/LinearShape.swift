import Foundation

/// What Linear's answers looked like in one read, for the log when a read fails: names, types and codes only.
/// Everything that comes from the server passes `name`, so no text, id, account detail or token gets in.
public struct LinearShape: Sendable {
    public private(set) var tools: [String] = []
    /// `ListIssues` takes a `view`; nil when it is not listed.
    public private(set) var hasView: Bool?
    public private(set) var steps: [String] = []

    public init() {}

    /// A name from the server as it may be logged: letters, `_`, `-`, `/` and `$` only. An id, a title or a token does not pass.
    static func name(_ text: String) -> String? {
        guard (1...48).contains(text.count), text.unicodeScalars.allSatisfy({ $0.isASCII && ($0.properties.isAlphabetic || "_-/$".unicodeScalars.contains($0)) }) else { return nil }
        return text
    }

    /// The names that may be logged, and how many were left out.
    static func names(_ all: [String], most: Int) -> String {
        let good = all.compactMap(name), shown = good.prefix(most), rest = all.count - shown.count
        return "[" + shown.joined(separator: " ") + (rest > 0 ? " +\(rest)" : "") + "]"
    }

    /// The top-level keys of an object, or its JSON type.
    static func keys(_ value: Any?) -> String {
        switch value {
        case nil: return "none"
        case let object as [String: Any]: return names(object.keys.sorted(), most: 12)
        case let list as [Any]: return "array(\(list.count))" + (list.first is [String: Any] ? keys(list.first) : "")
        case is String: return "string"
        case is NSNull: return "null"
        default: return "value"
        }
    }

    mutating func saw(tools listed: [[String: Any]]) {
        tools = listed.compactMap { $0["name"] as? String }
        hasView = listed.first { $0["name"] as? String == LinearOAuth.Tool.listIssues.rawValue }
            .map { (($0["inputSchema"] as? [String: Any])?["properties"] as? [String: Any])?["view"] != nil }
    }

    /// One answer of the conversation.
    mutating func saw(_ step: String, _ data: Data) {
        let plain = (try? JSONSerialization.jsonObject(with: data)) != nil
        guard let message = LinearOAuth.message(data) else {
            steps.append("\(step): \(data.isEmpty ? "empty" : plain ? "json, no message" : "not json, \(data.count) bytes")")
            return
        }
        var parts = [plain ? "json" : "stream"]
        if let error = message["error"] as? [String: Any] { parts.append("error \((error["code"] as? Int).map(String.init) ?? "without a code")") }
        else if let result = message["result"] as? [String: Any] {
            parts.append("result \(Self.keys(result))")
            if let version = result["protocolVersion"] as? String {
                // A date: digits and dashes.
                parts.append("protocol \(version.count == 10 && version.allSatisfy { $0.isASCII && ($0.isNumber || $0 == "-") } ? version : "?")")
            }
            if result["isError"] as? Bool == true { parts.append("tool error") }
            if let content = result["content"] as? [[String: Any]] {
                let kinds = content.prefix(4).map { block -> String in
                    let kind = (block["type"] as? String).flatMap(Self.name) ?? "?"
                    guard let text = block["text"] as? String else { return kind }
                    return "\(kind) \((try? JSONSerialization.jsonObject(with: Data(text.utf8))).map { Self.keys($0) } ?? "not json")"
                }
                parts.append("content \(content.count): \(kinds.joined(separator: ", "))")
            }
            if let structured = result["structuredContent"] { parts.append("structured \(Self.keys(structured))") }
        } else { parts.append("message \(Self.keys(message))") }
        steps.append("\(step): \(parts.joined(separator: ", "))")
    }

    /// One line for the log.
    public var line: String {
        let view = hasView.map { $0 ? "ListIssues has view" : "ListIssues has no view" } ?? "no ListIssues"
        return (["\(tools.count) tools \(Self.names(tools, most: 200))", view] + steps).joined(separator: "; ")
    }
}
