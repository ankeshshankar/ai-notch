import DashCore
import Foundation

/// Made-up readings for the All checks page, put through the shared rules with the sample limits.
@MainActor
enum ChecksFixture {
    static let names = ["fine", "failing", "look", "notread", "sudden", "quiet", "reading", "nolimits"]

    static func state(_ name: String, query: String = "") -> ChecksState {
        ChecksState(reading(name), delays: ChecksState.delays(name == "nolimits" ? nil : LaunchConfig.sampleForReleases), query: query, goes: goes)
    }

    /// As in the app: a missing key goes to Setup, everything else to its source.
    static func goes(_ c: LaunchCheck) -> ChecksLink {
        c.gap == .setup ? .setup : .web(URL(string: c.asked == "PostHog" ? "https://us.posthog.com" : c.asked == "Expo" ? "https://expo.dev" : "https://app.datadoghq.com")!, c.asked == "PostHog" ? .posthog : c.asked == "Expo" ? .expo : .datadog)
    }

    static func reading(_ name: String) -> LaunchChecksFeed.Reading {
        let now = ProductionFixture.clock
        var out = LaunchChecksFeed.Reading()
        guard let c = LaunchConfig.sampleForReleases, name != "nolimits" else { out.problem = "launch.json is not in ~/.claude/notch"; return out }
        out.checks = LaunchChecks.make(input(name), c); out.since = now - 5400; out.readAt = name == "reading" ? 0 : now
        // What changed, by the real comparison with a look when all was fine.
        var old = LaunchSnapshot(at: out.since), new = LaunchSnapshot(at: now)
        for k in LaunchChecks.make(input("fine"), c) { old.hues[k.id.rawValue] = k.hue.rawValue }
        if name == "fine" { old.hues[LaunchCheck.ID.signIn.rawValue] = LHue.warn.rawValue }
        if name == "fine" || name == "failing" { new.builds["b"] = "iPhone build: 1.2.0 (48)" }
        if name == "failing" { old.flags["new-sign-in"] = false; new.flags["new-sign-in"] = true }
        if name != "reading" { out.changes = LaunchChanges.diff(old: old, new: new, checks: out.checks) }
        return out
    }

    static func input(_ name: String) -> LaunchCheckInput {
        var i = LaunchCheckInput()
        if name == "reading" { return i }
        func app(_ steps: [Int]) -> NewAppReading { NewAppReading(observeUsers: 640, observeEvents: 9000, errorUsers: 2, coldP90: 1.2, ttiP90: 1.9, posthogEvents: 4200, funnel: steps, version: "1.2.0") }
        i.server = ProductionFixture.hour(errors: 0.1, ms: 180); i.sudden = APIReading(hits: 5000, hits5xx: 5, p95Seconds: 0.18, baselineHits: nil)
        i.app = app([]); i.people = app([1240, 1178, 1091])
        var monitors = (1...52).map { MonitorLite(name: $0 == 3 ? "sample messages" : "Monitor \($0)", status: "OK", tags: []) }
        i.release = (LaunchRow(id: .release, hue: .ok, value: "", rule: "", headline: "", source: .eas), "1.2.0 is built and sent to both stores.")
        switch name {
        case "failing": i.people = app([1240, 720, 298])
        case "look":
            i.server = ProductionFixture.hour(errors: 0.1, ms: 640)
            i.release = (LaunchRow(id: .release, hue: .warn, value: "", rule: "", headline: "", source: .eas), "1.3.0 is built, not sent to Google Play yet.")
        case "notread":
            i.app = nil; i.people = nil; i.gaps = [.observe: .failed("eas observe did not answer"), .posthogNew: .setup]
        case "sudden":
            i.server = ProductionFixture.hour(errors: 0.8, ms: 180); i.sudden = APIReading(hits: 5000, hits5xx: 155, p95Seconds: 0.18, baselineHits: nil)
        case "quiet":
            i.server = APIReading(hits: 40, hits5xx: 1, p95Seconds: 0.2, baselineHits: 60); i.sudden = APIReading(hits: 9, hits5xx: 1, p95Seconds: 0.2, baselineHits: nil)
            monitors[10].status = "No Data"; monitors[11].status = "No Data"
        default: break
        }
        i.monitors = monitors; i.monitorTotal = monitors.count
        return i
    }
}
