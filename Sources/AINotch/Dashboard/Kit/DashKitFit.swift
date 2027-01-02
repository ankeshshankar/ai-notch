import AppKit
import SwiftUI

/// Whether words fit, decided by measuring them. Words are drawn whole or not at all.
enum DKFit {
    struct Words: Equatable { var text: String; var size: CGFloat }

    nonisolated(unsafe) private static let cache: NSCache<NSString, NSNumber> = { let c = NSCache<NSString, NSNumber>(); c.countLimit = 4000; return c }()

    static func width(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight = .semibold) -> CGFloat {
        let key = "\(size)|\(weight.rawValue)|\(text)" as NSString
        if let hit = cache.object(forKey: key) { return CGFloat(hit.doubleValue) }
        let w = (text as NSString).size(withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)]).width
        cache.setObject(NSNumber(value: Double(w)), forKey: key)
        return w
    }

    /// In the size and weight of a kit text.
    static func width(_ text: String, _ t: DKType) -> CGFloat { width(text, t.size, t.ns) }
    static func name(_ text: String, width: CGFloat, _ t: DKType, lines: Int = 1) -> [String] { name(text, width: width, size: t.size, weight: t.ns, lines: lines) }

    /// For a bar: the words on one line, one size smaller when that is what fits, else on two lines of whole words when
    /// the bar is tall enough; nil when nothing holds all of them, and then the bar has no words.
    static func words(_ text: String?, width: CGFloat, size: CGFloat = 11.5, height: CGFloat) -> Words? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        if Self.width(text, size) + 12 <= width { return Words(text: text, size: size) }
        // Measured in the weight the bars are drawn in: here every point counts.
        if Self.width(text, size - 1, .medium) + 8 <= width { return Words(text: text, size: size - 1) }
        guard height >= 24 else { return nil }
        for small in height >= 28 ? [size - 1, size - 1.5] : [size - 2] {
            if let two = split(text, size: small, weight: .medium), two.widest + 7 <= width { return Words(text: two.lines.joined(separator: "\n"), size: small) }
        }
        return nil
    }
    /// From one line of a bar's words to the next.
    static func pitch(_ size: CGFloat) -> CGFloat { size + (size < 10 ? 1.5 : 2.5) }

    /// The best split in two lines of whole words.
    private static func split(_ text: String, size: CGFloat, weight: NSFont.Weight = .semibold) -> (lines: [String], widest: CGFloat)? {
        let parts = text.split(separator: " ").map(String.init)
        guard parts.count > 1, parts.count <= 24 else { return nil }
        return (1..<parts.count).map { i -> (lines: [String], widest: CGFloat) in
            let lines = [parts[..<i].joined(separator: " "), parts[i...].joined(separator: " ")]
            return (lines, lines.map { Self.width($0, size, weight) }.max() ?? 0)
        }.min { $0.widest < $1.widest }
    }

    /// For a name in a column of known width: as many whole words as fit on `lines` lines. An ellipsis says words were
    /// left out; the caller puts the full text on hover.
    static func name(_ text: String, width: CGFloat, size: CGFloat, weight: NSFont.Weight = .semibold, lines: Int = 2) -> [String] {
        var out: [String] = [], line = ""
        let parts = text.split(whereSeparator: \.isWhitespace).map(String.init)
        for part in parts {
            let next = line.isEmpty ? part : line + " " + part
            if Self.width(next, size, weight) <= width { line = next; continue }
            if out.count + 1 < lines, !line.isEmpty { out.append(line); line = part; continue }
            // No more room: this line gives up words until the ellipsis fits.
            var kept = line.isEmpty ? [part] : line.split(separator: " ").map(String.init)
            while kept.count > 1, Self.width(kept.joined(separator: " ") + "\u{2026}", size, weight) > width { kept.removeLast() }
            kept[kept.count - 1] = bare(kept[kept.count - 1])
            out.append(kept.joined(separator: " ") + "\u{2026}")
            return out
        }
        if !line.isEmpty { out.append(line) }
        return out
    }

    /// The text, then the text with fewer and fewer words down to one, for `DKWords`. A long text goes in steps of two at
    /// first: the row tries each of them. No comma stands before the ellipsis.
    static func shorter(_ text: String) -> [String] {
        let parts = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard parts.count > 1 else { return [text] }
        var out: [String] = [parts.joined(separator: " ")]
        for n in (1..<min(parts.count, 37)).reversed() where n <= 12 || n % 2 == 0 {
            var few = Array(parts[..<(n - 1)])
            few.append(bare(parts[n - 1]))
            out.append(few.joined(separator: " ") + "\u{2026}")
        }
        return out
    }

    /// A word without the comma after it.
    private static func bare(_ word: String) -> String {
        var end = word
        while let last = end.last, ",.;:-".contains(last), end.count > 1 { end.removeLast() }
        return end
    }
}

/// The first of `lines` that fits, else `last`. `ViewThatFits` makes every view it may choose from; here the next ones are
/// made only when none of those before fits. In most rows the first one does.
struct DKFirstFit<Line: View, Last: View>: View {
    let lines: [String]
    /// How many are made at once.
    var count = 4
    @ViewBuilder let line: (String) -> Line
    @ViewBuilder let last: () -> Last

    var body: some View {
        ViewThatFits(in: .horizontal) {
            // By place, not by words: `ViewThatFits` stops the app when two of its lines are the same.
            ForEach(Array(lines.prefix(count).enumerated()), id: \.offset) { line($0.element) }
            if lines.count > count { DKFirstFit(lines: Array(lines.dropFirst(count)), line: line, last: last) } else { last() }
        }
    }
}

/// One line of text that drops whole words when it does not fit, after the shorter ways to say it, if there are any;
/// hover and VoiceOver have all of it.
struct DKWords: View {
    let text: String
    let others: [String]
    /// The part of the text that says something failed: red, as much of it as is shown.
    let bad: String?
    init(_ text: String, else others: [String] = [], bad: String? = nil) { self.text = text; self.others = others; self.bad = bad }

    private func line(_ s: String) -> Text {
        guard let bad, !bad.isEmpty else { return Text(s) }
        var out = AttributedString(s)
        if let whole = out.range(of: bad, options: .caseInsensitive) { out[whole].foregroundColor = DK.red }
        else if let from = text.range(of: bad)?.lowerBound, s.hasPrefix(text[..<from]) {
            out[out.index(out.startIndex, offsetByCharacters: text.distance(from: text.startIndex, to: from))...].foregroundColor = DK.red
        }
        return Text(out)
    }
    var body: some View {
        let last = others.last ?? text
        DKFirstFit(lines: (others.isEmpty ? [] : [text] + others.dropLast()) + DKFit.shorter(last), count: 1) { line($0).lineLimit(1).fixedSize() } last: {
            // Not even the first word fits: cut it in its middle, never run out of the row.
            Text(last.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? text).lineLimit(1).truncationMode(.middle)
        }
        .help(text)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityAddTraits(.isStaticText)
    }
}
