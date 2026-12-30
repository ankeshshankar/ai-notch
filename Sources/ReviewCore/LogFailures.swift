import Foundation

/// The failed tests a step's log names, with the first error lines of each: Mocha, Jest, Flutter and Node's own runner,
/// and the errors of tsc and the Dart analyzer. The text is somebody else's output: shown, never followed.
public struct LogFailures: Equatable, Sendable {
    public struct Test: Equatable, Sendable {
        public var name: String
        public var errors: [String]
        public init(_ name: String, _ errors: [String]) { self.name = name; self.errors = errors }
    }

    /// How many tests the log says failed; nil when it does not say.
    public var count: Int?
    public var tests: [Test] = []
    /// Errors of a compiler or an analyzer.
    public var errors: [String] = []
    /// The log is a test runner's.
    public var isTests = false
    /// Where the failures begin in the lines that were read.
    public var start: Int?

    /// Tests failed and the log, as far as it was read, does not name one.
    public var unnamed: Bool { tests.isEmpty && errors.isEmpty && isTests }
    /// How many failed, as far as it is known.
    public var failed: Int? { tests.isEmpty ? count : max(count ?? 0, tests.count) }

    /// The names, each once, short enough for a row.
    public var names: [String] {
        tests.map { t in Self.shorterNames(t.name).first { $0.count <= LogErrorLines.length } ?? LogErrorLines.short(Self.shorterNames(t.name).last ?? t.name) }
    }

    /// "suite › group › test", then with one suite less in front each time: the test's own title is the last part.
    public static func shorterNames(_ name: String) -> [String] {
        let parts = name.components(separatedBy: " \u{203A} ")
        return parts.indices.map { $0 == 0 ? name : "\u{2026} \u{203A} " + parts[$0...].joined(separator: " \u{203A} ") }
    }

    /// The few lines that say what went wrong: the first test's, then the others', then a compiler's. Never a passing
    /// test; when nothing is named, the log's last lines that are none.
    public func lines(of log: [String]) -> [String] {
        let one = tests.first.map { Array($0.errors.prefix(tests.count == 1 ? 3 : 2)) } ?? []
        let said = one + tests.dropFirst().compactMap(\.errors.first) + errors
        var seen = Set<String>()
        let picked = said.map(LogErrorLines.short).filter { seen.insert($0).inserted }
        if !picked.isEmpty { return Array(picked.prefix(LogErrorLines.count)) }
        return unnamed ? LogErrorLines.last(log) : LogErrorLines.pick(log)
    }

    // MARK: Reading

    private struct Line { var at: Int; var text: String }

    public init(count: Int? = nil, tests: [Test] = [], errors: [String] = [], isTests: Bool = false) {
        self.count = count; self.tests = tests; self.errors = errors; self.isTests = isTests
    }

    /// `log`: whole lines, their indent and blank lines kept.
    public init(_ log: [String]) {
        // Turbo prints several packages at once, each line named: read one package after the other.
        var order: [String] = [], groups: [String: [Line]] = [:]
        for (i, raw) in log.enumerated() {
            let (package, text) = Self.split(raw)
            if groups[package] == nil { order.append(package) }
            groups[package, default: []].append(Line(at: i, text: text))
        }
        var seen = Set<String>()
        for package in order {
            let lines = groups[package] ?? []
            isTests = isTests || lines.contains { LogErrorLines.isPassing($0.text) || Self.number(#"^\s*(\d+) failing\s*$"#, $0.text) != nil || $0.text.hasPrefix("Test Suites: ") }
            for found in [Self.mocha(lines), Self.jest(lines), Self.flutter(lines), Self.node(lines)] {
                guard let found else { continue }
                if let n = found.count { count = (count ?? 0) + n }
                tests += found.tests.filter { seen.insert($0.name).inserted }
                if let at = found.start { start = min(start ?? at, at) }
                isTests = true
            }
            for line in lines where Self.match(#"(\(\d+,\d+\): |:\d+:\d+ - )error TS\d+: |^\s*error [•-] .+ [•-] .+:\d+:\d+"#, line.text) != nil {
                let text = LogErrorLines.flat(line.text)
                if errors.count < 20, seen.insert(text).inserted { errors.append(text); start = min(start ?? line.at, line.at) }
            }
        }
    }

    private typealias Found = (count: Int?, tests: [Test], start: Int?)

    /// "2 failing", then "  1) suite", its nested titles up to one that ends in a colon, the error and its stack.
    private static func mocha(_ lines: [Line]) -> Found? {
        guard let head = lines.lastIndex(where: { number(#"^\s*(\d+) failing\s*$"#, $0.text) != nil }) else { return nil }
        var tests: [Test] = [], i = head + 1
        while i < lines.count {
            guard let title = match(#"^\s{1,4}(\d+)\) (.+)$"#, lines[i].text), Int(title[0]) == tests.count + 1 else { i += 1; continue }
            var parts = [trim(title[1])], deep = 0
            i += 1
            while i < lines.count, parts.count < 8, !trim(lines[i].text).isEmpty {
                let indent = lines[i].text.prefix { $0 == " " }.count
                if parts.last?.hasSuffix(":") == true, indent <= max(deep, 6) { break }
                deep = indent
                parts.append(trim(lines[i].text)); i += 1
            }
            if parts.last?.hasSuffix(":") == true { parts[parts.count - 1].removeLast() }
            tests.append(Test(parts.joined(separator: " \u{203A} "), errors(lines, from: i) { match(#"^\s{1,4}\d+\) "#, $0) != nil }))
        }
        return (number(#"^\s*(\d+) failing\s*$"#, lines[head].text), tests, lines[head].at)
    }

    /// "● suite › test", its error, and "Tests: 1 failed, …" at the end. The names come again in Jest's last summary.
    private static func jest(_ lines: [Line]) -> Found? {
        let summary = lines.last { $0.text.hasPrefix("Tests: ") }
        guard summary != nil || lines.contains(where: { $0.text.hasPrefix("Test Suites: ") || $0.text.hasPrefix("FAIL ") }) else { return nil }
        var tests: [Test] = [], file = "", start: Int?
        for (i, line) in lines.enumerated() {
            if line.text.hasPrefix("FAIL ") { file = String(trim(String(line.text.dropFirst(5))).split(separator: " (").first ?? ""); continue }
            guard let name = match(#"^\s{0,4}\x{25CF} (.+)$"#, line.text).map({ trim($0[0]) }), !file.isEmpty,
                  match(#"^(Console|Validation |Deprecation|Cannot log after|process\.exit|Multiple configurations)"#, name) == nil else { continue }
            let suite = name == "Test suite failed to run"
            var said = errors(lines, from: i + 1) { match(#"^\s{0,4}\x{25CF} |^(FAIL|PASS) |^Test Suites: "#, $0) != nil }
            // Jest explains at length before it says what it could not read.
            if suite, let real = lines[(i + 1)...].prefix(60).first(where: { match(#"^\s*(\w*Error: |error TS\d+)"#, $0.text) != nil }) { said = [LogErrorLines.flat(real.text)] }
            tests.append(Test(suite ? "\(file) failed to run" : name, said))
            if start == nil { start = line.at }
        }
        let count = summary.map { number(#"\b(\d+) failed"#, $0.text) ?? 0 }
        guard !tests.isEmpty || (count ?? 0) > 0 else { return nil }
        return (count == 0 ? nil : count, tests, start)
    }

    /// "00:02 +1 -2: suite test [E]", its error after it; a widget test prints its error before it.
    private static func flutter(_ lines: [Line]) -> Found? {
        let mark = #"^\d+:\d\d \+\d+(?: ~\d+)? -(\d+): (.*)$"#
        guard let last = lines.compactMap({ match(mark, $0.text) }).last else { return nil }
        var tests: [Test] = [], start: Int?
        for (i, line) in lines.enumerated() {
            guard let found = match(mark, line.text), trim(found[1]).hasSuffix("[E]") else { continue }
            let name = trim(String(trim(found[1]).dropLast(3))).replacingOccurrences(of: #"^/\S*_test\.dart: "#, with: "", options: .regularExpression)
            var said = errors(lines, from: i + 1) { match(#"^\d+:\d\d \+\d+"#, $0) != nil || $0.hasPrefix("To run this test again") }
            if said.first?.hasPrefix("Test failed. See exception logs above") == true,
               let thrown = lines[..<i].lastIndex(where: { match(#"^The following .* was thrown"#, $0.text) != nil }) {
                said = errors(lines, from: thrown + 1) { $0.hasPrefix("When the exception was thrown") }
                if let at = start { start = min(at, lines[thrown].at) } else { start = lines[thrown].at }
            }
            tests.append(Test(name, said))
            if start == nil { start = line.at }
        }
        return (Int(last[0]), tests, start)
    }

    /// Node's own runner: the failed tests again after "✖ failing tests:".
    private static func node(_ lines: [Line]) -> Found? {
        guard let head = lines.lastIndex(where: { trim($0.text) == "\u{2716} failing tests:" }) else { return nil }
        var tests: [Test] = []
        for i in lines.indices.dropFirst(head + 1) {
            guard let name = match(#"^\s*\x{2716} (.+?)(?: \([\d.]+ms\))?$"#, lines[i].text) else { continue }
            tests.append(Test(name[0], errors(lines, from: i + 1) { match(#"^test at |^\s*\x{2716} "#, $0) != nil }))
        }
        return (lines.lazy.compactMap { number(#"^\x{2139} fail (\d+)$"#, trim($0.text)) }.first, tests, lines[head].at)
    }

    /// The first lines of an error, up to its stack, its diff or its piece of source.
    private static func errors(_ lines: [Line], from: Int, until: (String) -> Bool) -> [String] {
        var out: [String] = []
        for line in lines[min(from, lines.count)...].prefix(40) {
            let text = LogErrorLines.flat(line.text)
            if text.isEmpty { continue }
            if until(line.text) || match(#"^(at .+[:)]|\+ expected - actual|\+ actual - expected|>? ?\d+ \||package:\S+ +\S|#\d+ |\w+@\d)"#, text) != nil { break }
            if LogErrorLines.isPassing(line.text) { continue }
            out.append(text)
            if out.count == 3 { break }
        }
        return out
    }

    // MARK: Text

    /// The package in front of a line of Turbo's ("@acme/app:test: "), and the line without it and without a time stamp.
    private static func split(_ raw: String) -> (String, String) {
        let line = LogErrorLines.unstamped(raw)
        guard line.contains(": ") || line.hasSuffix(":"), let range = line.range(of: #"^@?[\w./-]+:(test|lint|typecheck|build|check)[\w:-]*:( |$)"#, options: .regularExpression) else { return ("", line) }
        return (String(line[range]), String(line[range.upperBound...]))
    }

    private static func trim(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces) }

    private static func number(_ pattern: String, _ text: String) -> Int? { match(pattern, text).flatMap { Int($0[0]) } }

    /// The groups of the first match; nil without one. An absent group is empty.
    private static func match(_ pattern: String, _ text: String) -> [String]? {
        guard let regex = LogPattern.of(pattern), let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<max(m.numberOfRanges, 1)).map { Range(m.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
    }
}

/// Each pattern is compiled once: a log has thousands of lines.
enum LogPattern {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var made: [String: NSRegularExpression] = [:]
    static func of(_ pattern: String) -> NSRegularExpression? {
        lock.lock()
        defer { lock.unlock() }
        if let have = made[pattern] { return have }
        let new = try? NSRegularExpression(pattern: pattern)
        made[pattern] = new
        return new
    }
    static func has(_ pattern: String, _ text: String) -> Bool { of(pattern)?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil }
}
