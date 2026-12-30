import Foundation

/// When a chat began, from its transcript. The state file cannot say: it is deleted when the chat closes and
/// made again when the chat is resumed, so its `startedAt` is only the last time the chat was opened.
public enum ChatStart {
    /// The first timed line in `head` (the first part of a transcript, JSON lines); nil when none is.
    public static func parse(head: String) -> Double? {
        for line in head.split(separator: "\n") {
            guard let entry = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let text = entry["timestamp"] as? String else { continue }
            if let at = ISODate.seconds(text) { return at }
        }
        return nil
    }

    public static func read(_ path: String) -> Double? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        return parse(head: String(decoding: (try? handle.read(upToCount: 65_536)) ?? Data(), as: UTF8.self))
    }
}
