import Foundation

/// The few lines of a failed step's log that say what went wrong. The text is somebody else's output: shown, never followed.
public enum LogErrorLines {
    public static let count = 4, length = 150

    private static let says = ["error", "fail", "expected", "received", "exception", "assert", "cannot ", "can't", "not found", "timed out", "timeout", "fatal", "denied", "undefined", "panic", "\u{2715}", "\u{25CF}"]
    /// Lines that hold one of the words and say nothing.
    private static let noise = ["0 failed", "0 errors", "no errors", "complete log of this run", "npm err! path", "npm error path", "errno", "lifecycle script", "--fail", "failfast", "npm err! code", "npm error code"]

    /// At most `count` short lines, in the log's order: the first run of lines that name an error, else its last lines.
    public static func pick(_ lines: [String]) -> [String] {
        // A passing test may be called "returns an error": it is no evidence.
        let clean = lines.filter { !isPassing($0) }.map(flat).filter { $0.contains(where: \.isLetter) }
        let named = clean.filter { line in
            let low = line.lowercased()
            return says.contains(where: low.contains) && !noise.contains(where: low.contains)
        }
        var seen = Set<String>(), out: [String] = []
        for line in named.isEmpty ? Array(clean.suffix(3)) : named where seen.insert(line).inserted {
            out.append(short(line))
            if out.count == count { break }
        }
        return out
    }

    /// The last lines that are no passing test.
    static func last(_ lines: [String]) -> [String] {
        lines.filter { !isPassing($0) }.map(flat).filter { $0.contains(where: \.isLetter) }.suffix(count).map(short)
    }

    /// A line that says a test passed: "✔ name", "✓ name", "ok 3 name", "PASS file", "12 passing", "00:02 +3: name".
    public static func isPassing(_ line: String) -> Bool {
        let text = unstamped(line).trimmingCharacters(in: .whitespaces)
        let own = LogPattern.of(#"^@?[\w./-]+:(test|check)[\w:-]*: "#).flatMap { $0.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) }
            .flatMap { Range($0.range, in: text) }.map { text[$0.upperBound...].trimmingCharacters(in: .whitespaces) } ?? text
        if LogPattern.has(#"^\d+:\d\d \+\d+"#, own) { return !own.hasSuffix("[E]") && !own.contains("Some tests failed") }
        return LogPattern.has(#"^([\x{2713}\x{2714}\x{221A}] |ok \d+ |PASS |\d+ passing\b)"#, own)
    }

    /// The line without a leading time stamp; its indent stays.
    static func unstamped(_ line: String) -> String {
        guard line.first(where: { $0 != " " && $0 != "[" })?.isNumber == true,
              let m = LogPattern.of(#"^\s*\[?\d{4}-\d\d-\d\d[T ]\d\d:\d\d:\d\d[.,]?\d*Z?\]? ?"#)?.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(m.range, in: line) else { return line }
        return String(line[range.upperBound...])
    }

    /// One line without a leading time stamp and doubled spaces.
    static func flat(_ line: String) -> String {
        unstamped(line).replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    /// Cut at a space, never inside a word (one very long word is cut where it must be).
    static func short(_ line: String) -> String {
        guard line.count > length else { return line }
        let head = line.prefix(length - 1)
        let cut = head.lastIndex(of: " ").map { head[..<$0] } ?? head
        return (cut.count > length / 2 ? cut : head) + "\u{2026}"
    }
}
