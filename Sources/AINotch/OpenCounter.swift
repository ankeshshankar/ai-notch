import Foundation
import NotchCore

/// Counts which panel of the notch and which page of the dashboard is opened (`OpenCounts`). A dev run writes only in the
/// scratch folder it was given, never in the app's own count.
@MainActor
enum OpenCounter {
    private static var counts: OpenCounts?
    private static let queue = DispatchQueue(label: "notch.opens", qos: .utility)

    private static let file: URL? = {
        if let dir = ProcessInfo.processInfo.environment["CLAUDE_NOTCH_SESSIONS"], !dir.isEmpty {
            return URL(fileURLWithPath: dir, isDirectory: true).appendingPathComponent("opens.json")
        }
        return FailureLauncher.isDevRun ? nil : NotchPaths.sessions.deletingLastPathComponent().appendingPathComponent("opens.json")
    }()

    static func panel(_ name: String) { add("panel \(name)") }
    static func page(_ pane: DashPane) { add("page \(pane.rawValue)") }

    private static func add(_ name: String) {
        guard let file else { return }
        var now = counts ?? OpenCounts(data: try? Data(contentsOf: file))
        now.add(name, day: DayLog.day(of: Date().timeIntervalSince1970))
        counts = now
        let data = now.data
        queue.async { try? data?.write(to: file, options: .atomic) }
    }
}
