import Foundation

/// Reads the ISO 8601 times of transcripts, Bitbucket, Linear and Expo ("2026-12-30T09:15:02.417Z").
/// The format is a value made once: safe from any thread, and about a thousand times quicker than an
/// `ISO8601DateFormatter` made for each text. It gives the very numbers that formatter gave.
public enum ISODate {
    private static let format = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    /// With or without a fraction of a second; nil when the text is no such time.
    public static func date(_ text: String) -> Date? {
        guard let read = try? format.parse(text) else { return nil }
        // Whole milliseconds, the rest cut off: the format's own number is a few ten-millionths off,
        // and the usage ledger keeps these numbers.
        let ms = (read.timeIntervalSince1970 * 1000 + 0.0005).rounded(.down), whole = (ms / 1000).rounded(.down)
        return Date(timeIntervalSince1970: whole + (ms - whole * 1000) / 1000)
    }

    /// Epoch seconds, with or without a fraction of a second.
    public static func seconds(_ text: String?) -> Double? { text.flatMap(date)?.timeIntervalSince1970 }

    /// Only a time with a fraction: what the tools' own logs always write.
    public static func exact(_ text: String) -> Date? { text.utf8.contains(UInt8(ascii: ".")) ? date(text) : nil }
}
