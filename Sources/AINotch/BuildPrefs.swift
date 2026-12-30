import Foundation

/// Which builds and pipeline runs count, as saved: Mine or All, and the muted repositories. Older versions also
/// saved pinned runs and a branch filter; nothing can show or change those any more, so they are left as they are.
struct PipelinePrefs: Equatable {
    enum Scope: String { case mine, all }

    var scope: Scope = .mine
    /// "ws/repo" for a Bitbucket repository, "eas" for EAS builds.
    var muted: Set<String> = []

    private static let key = "pipelines.prefs"

    init(saved: [String: Any]? = nil) {
        guard let saved else { return }
        scope = Scope(rawValue: saved["scope"] as? String ?? "") ?? .mine
        muted = Set(saved["muted"] as? [String] ?? [])
    }

    /// As saved, with whatever else an older version kept there.
    func saved(over old: [String: Any]?) -> [String: Any] {
        (old ?? [:]).merging(["scope": scope.rawValue, "muted": muted.sorted()]) { _, new in new }
    }

    static func load() -> PipelinePrefs { PipelinePrefs(saved: UserDefaults.standard.dictionary(forKey: key)) }

    func save() {
        UserDefaults.standard.set(saved(over: UserDefaults.standard.dictionary(forKey: Self.key)), forKey: Self.key)
    }
}

/// The public status pages of EAS and Bitbucket, every 10 minutes: nil while operational, else a
/// few words and the page's own description.
struct ServiceHealth: Equatable, Sendable {
    var eas: String?
    var easDetail: String?
    var bitbucket: String?
    var bitbucketDetail: String?
}

final class ServiceStatusPoller: @unchecked Sendable {
    private let queue = DispatchQueue(label: "ai-notch.status", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var last = ServiceHealth()
    private let onChange: @Sendable (ServiceHealth) -> Void

    static let every: Double = 600

    init(onChange: @escaping @Sendable (ServiceHealth) -> Void) {
        self.onChange = onChange
    }

    func start() {
        queue.async { [self] in
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 5, repeating: Self.every, leeway: .seconds(30))
            timer.setEventHandler { [weak self] in self?.poll() }
            timer.resume()
            self.timer = timer
        }
    }

    private func poll() {
        if BuildPolling.isScreenLocked { return }
        var next = last
        // EAS: the "EAS Build" component of Expo's page.
        if let object = fetch("https://status.expo.dev/api/v2/summary.json"),
           let components = object["components"] as? [[String: Any]] {
            let build = components.first { ($0["name"] as? String) == "EAS Build" }
            let state = build?["status"] as? String ?? "operational"
            next.eas = state == "operational" ? nil : Self.words(state)
            let incident = (object["incidents"] as? [[String: Any]])?.first?["name"] as? String
            next.easDetail = state == "operational" ? nil : "EAS Build: \(state.replacingOccurrences(of: "_", with: " "))\(incident.map { ". \($0)" } ?? "")"
        }
        // Bitbucket: the page's overall indicator.
        if let object = fetch("https://bitbucket.status.atlassian.com/api/v2/status.json"),
           let status = object["status"] as? [String: Any] {
            let indicator = status["indicator"] as? String ?? "none"
            next.bitbucket = indicator == "none" ? nil : (indicator == "minor" ? "degraded" : indicator == "major" ? "outage" : indicator)
            next.bitbucketDetail = indicator == "none" ? nil : status["description"] as? String
        }
        if next != last {
            last = next
            onChange(next)
        }
    }

    private static func words(_ state: String) -> String {
        switch state {
        case "degraded_performance": return "degraded"
        case "partial_outage": return "partial outage"
        case "major_outage": return "outage"
        case "under_maintenance": return "maintenance"
        default: return state.replacingOccurrences(of: "_", with: " ")
        }
    }

    private func fetch(_ string: String) -> [String: Any]? {
        guard let url = URL(string: string) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = EASGraphQL.syncData(request), response.statusCode == 200 else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}
