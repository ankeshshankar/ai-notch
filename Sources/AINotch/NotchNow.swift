import DashCore
import Foundation
import NotchCore

// Plain words for the opened notch beside the things that need you: a few quiet notices, who works, who finished, and
// the footer under a page.

/// Where a click on a notice or a footer part leads.
enum NotchGo: Equatable {
    case panel(String), alert(String?), chat(String), dashboard
    /// From a panel back to the page.
    case page
}

/// Something worth knowing that is not in the "needs you" number.
struct NotchNotice: Equatable, Identifiable {
    enum Tone: Equatable { case red, amber, quiet }
    var id: String
    var symbol: String
    var text: String
    var tone: Tone
    var go: NotchGo
}

struct NotchFooter: Equatable {
    enum Prod: Equatable {
        case healthy, warning, unknown
        /// This many alerts are open and not snoozed: the number the card above counts.
        case alert(Int)
        /// This many alerts are open, and all of them are snoozed.
        case snoozed(Int)
    }
    /// Nil when Production is off in Setup.
    var prod: Prod?
    var background = 0
    /// "Weekly limit 86%", with the part used for the ring; `hot` near the end of it.
    struct Limit: Equatable { var name: String; var percent: Double; var text: String { "\(name) \(Int(percent.rounded()))%" } }
    var limit: Limit?

    /// The weekly limit; the 5-hour one takes its place when it is nearly used up and further along.
    static func limit(fiveHour: Double?, weekly: Double?) -> Limit? {
        if let five = fiveHour, five >= 80, five > (weekly ?? 0) { return Limit(name: "5-hour limit", percent: five) }
        return (weekly.map { Limit(name: "Weekly limit", percent: $0) }) ?? fiveHour.map { Limit(name: "5-hour limit", percent: $0) }
    }

    static func words(_ prod: Prod) -> String {
        switch prod {
        case .healthy: "Production healthy"
        case .warning: "Production warning"
        case .alert(let n): n > 1 ? "Production: \(n) alerts" : "Production alert"
        case .unknown: "Production not checked"
        case .snoozed(let n): "Production: \(n) alert\(n == 1 ? "" : "s"), snoozed"
        }
    }
}

/// "2 background tasks", or "2 in background" where that does not fit. The one name for them on every surface.
enum BackgroundWords {
    static func full(_ n: Int) -> String { n == 1 ? "1 background task" : "\(n) background tasks" }
    static func short(_ n: Int) -> String { "\(n) in background" }
}

enum NotchNow {
    static func workingTitle(_ n: Int) -> String { n == 1 ? "1 agent working" : "\(n) agents working" }

    /// "Push message wording finished 40 min ago."
    static func quietLine(_ sessions: [(name: String, finishedAt: Double)], now: Double) -> String {
        guard let last = sessions.max(by: { $0.finishedAt < $1.finishedAt }), now - last.finishedAt < 86_400 else { return "No agent is running." }
        return "\(last.name) finished \(PlainTime.ago(now - last.finishedAt))."
    }
}

/// The recorded hour (`SessionStore.dayHistory`), asked for again when it changes while the notch is open; nothing runs
/// while it is closed.
@MainActor
final class NotchHistory: ObservableObject {
    static let shared = NotchHistory()
    @Published private(set) var lanes: [String: DayLane] = [:]
    /// Changes closer together than this are read once.
    static let every: Duration = .seconds(1)

    /// Runs for as long as the notch is open.
    func follow(_ store: DayHistoryStore) async {
        for await _ in store.changes.$revision.values {
            await refresh(store)
            try? await Task.sleep(for: Self.every)
            if Task.isCancelled { return }
        }
    }

    func refresh(_ reading: any DayHistoryReading, now: Double = Date().timeIntervalSince1970) async {
        let found = await Task.detached(priority: .userInitiated) { reading.lanes(from: now - NotchLaneRows.hour, to: now) }.value
        let next = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        if next != lanes { lanes = next }
    }
}

@MainActor
extension NotchFooter {
    /// The one footer, under the page and under every panel.
    static func make(store: SessionStore, prod: ProdStore) -> NotchFooter {
        var out = NotchFooter()
        let now = store.now
        if prod.isOn {
            out.prod = prod.snapshot.access != .ok ? .unknown : prod.snoozedCount.map { .snoozed($0) } ?? (prod.level == .alert ? .alert(prod.askingCount) : prod.level == .warn ? .warning : prod.level == .ok ? .healthy : .unknown)
        }
        out.background = CommandsStore.shared.runningTotal(sessions: store.listed)
        let limits = shownLimits(store.claudeLimits)
        out.limit = limit(fiveHour: current(limits?.fiveHour, now: now)?.usedPercent, weekly: current(limits?.weekly, now: now)?.usedPercent)
        return out
    }
}

@MainActor
extension NotchNow {
    static func notices(builds: BuildStore, machine: MachineStore, vpn: VPNStore) -> [NotchNotice] {
        var out: [NotchNotice] = []
        if vpn.showsSlot { out.append(.init(id: "vpn", symbol: "lock.shield.fill", text: "VPN is off", tone: .amber, go: .panel(NotchController.vpnPanel))) }
        if machine.showsSlot { out.append(.init(id: "memory", symbol: "memorychip.fill", text: "Memory nearly full", tone: .amber, go: .panel(NotchController.machinePanel))) }
        if let review = NotchReviewRuns.shared.chip { out.append(.init(id: "review", symbol: "text.magnifyingglass", text: review, tone: .quiet, go: .panel(NotchController.agentsPanel))) }
        if builds.activeCount > 0 {
            out.append(.init(id: "builds", symbol: "shippingbox", text: builds.activeCount == 1 ? "1 build running" : "\(builds.activeCount) builds running", tone: .quiet, go: .dashboard))
        }
        return out
    }
}
