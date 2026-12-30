import Foundation
import NotchCore

/// The words for what the room shows without words: the window, the rail of light, the reel, the notch's own character.
/// Made from plain values, so a check can ask for every one of them.
enum StudioAbout {
    // MARK: the window

    static func window(_ state: NotchFooter.Prod, since: Double? = nil, until: Double? = nil, grey: String? = nil, release: StudioTag.Line? = nil, now: Double) -> StudioTag {
        func alerts(_ n: Int) -> String { n == 1 ? "1 alert" : "\(n) alerts" }
        let line: StudioTag.Line = switch state {
        case .healthy: .init(text: "All good")
        case .warning: .init(text: "A warning is open", tone: .amber)
        case .alert(let n): .init(text: alerts(n) + (since.map { ", open \(PlainTime.length(now - $0))" } ?? ""), tone: .red)
        case .snoozed(let n): .init(text: alerts(n) + ", snoozed" + (until.map { " until \(ClockTime.at($0))" } ?? ""))
        case .unknown: .init(text: grey ?? "Not checked")
        }
        return StudioTag(title: "Production", lines: [line] + (release.map { [$0] } ?? []))
    }

    /// The newest release of a linked service, for as long as it is watched after a push; one that looks worse stays for
    /// the hour its report is kept.
    static func release(_ reports: [DeployReport], now: Double) -> (boat: StudioScene.Release, line: StudioTag.Line)? {
        func start(_ r: DeployReport) -> Double { r.sincePushAt ?? r.changedAt ?? r.at }
        let watched = 1200.0
        guard let report = reports.filter({ now - start($0) < ($0.isWorse ? DeployReport.keepFor : watched) }).max(by: { start($0) < start($1) }) else { return nil }
        let age = max(0, now - start(report))
        // In steps of half a minute: the boat has no reason to be drawn again for less.
        let way = (min(0.95, age / watched) * 40).rounded(.down) / 40
        if report.isWorse { return (.init(progress: max(0.5, way), isBad: true), .init(text: "The new version looks worse", tone: .red)) }
        guard let state = report.verdict?.state, state != .collecting else { return (.init(progress: way), .init(text: "Release on its way, \(PlainTime.length(age))")) }
        return (.init(progress: 1), .init(text: "The new version is live"))
    }

    // MARK: the rail, the reel, the character

    /// The limit to watch first, as on the footer of the pages, and the other one under it.
    static func rail(_ limits: ToolLimits?, now: Double) -> StudioTag? {
        let five = current(limits?.fiveHour, now: now), week = current(limits?.weekly, now: now)
        guard let main = NotchFooter.limit(fiveHour: five?.usedPercent, weekly: week?.usedPercent) else { return nil }
        func words(_ name: String, _ used: Double) -> StudioTag.Line { .init(text: NotchFooter.Limit(name: name, percent: used).text, tone: used >= 90 ? .amber : .plain) }
        if main.name == "5-hour limit" {
            return StudioTag(title: main.text, lines: [five?.resetsAt.map { .init(text: "Full again at \(ClockTime.at($0))") }, week.map { words("Weekly limit", $0.usedPercent) }].compactMap { $0 })
        }
        return StudioTag(title: main.text, lines: [week?.resetsAt.map { .init(text: "New week \(ClockTime.day($0, now: now))") }, five.map { words("5-hour limit", $0.usedPercent) }].compactMap { $0 })
    }

    static func reel(_ count: Int, names: [String]) -> StudioTag? {
        guard count > 0 else { return nil }
        let shown = names.prefix(3), left = count - shown.count
        return StudioTag(title: BackgroundWords.full(count), lines: shown.map { .init(text: $0) } + (left > 0 && !shown.isEmpty ? [.init(text: "\(left) more")] : []))
    }

    /// The notch's own character on its stool. `quiet` is said when nobody works and nothing waits.
    static func host(needs: Int, working: Int, hasAlert: Bool, quiet: String) -> StudioTag {
        let line: StudioTag.Line = hasAlert ? .init(text: "Watching production", tone: .red) : needs > 0 ? .init(text: needs == 1 ? "1 needs you" : "\(needs) need you", tone: .amber)
            : .init(text: working > 0 ? NotchNow.workingTitle(working) : quiet)
        return StudioTag(title: "Notch", lines: [line])
    }

    // MARK: closed

    /// What the closed notch says without words, for VoiceOver: the first thing that is true, as in StudioEngine.slot.
    static func closed(_ scene: StudioScene, isLidAwake: Bool = false) -> String {
        let working = scene.agents.filter { $0.status == .working }.count
        let first = scene.frontItem.map { "\($0.name) \($0.what)" + (scene.items.count > 1 ? ", \(scene.items.count - 1) more" : "") } ?? (working > 0 ? NotchNow.workingTitle(working) : "Nothing needs you")
        return first + (isLidAwake ? ", staying awake with the lid closed" : "")
    }

    // MARK: the menu

    static let pages: [(title: String, panel: String)] = [
        ("Agents", NotchController.agentsPanel), ("Pull requests", NotchController.pullRequestsPanel), ("Board", NotchController.boardPanel),
        ("Usage", "Usage"), ("Code", "Code"), ("Background tasks", NotchController.commandsPanel), ("Machine", NotchController.machinePanel),
        ("VPN", NotchController.vpnPanel), ("Production", NotchController.prodPanel)]

    /// A page whose feature is off in Setup would open empty, so it is not offered.
    static func menu(off: Set<String>, isPinned: Bool) -> [StudioMenuItem] {
        pages.filter { !off.contains($0.panel) }.map { StudioMenuItem(id: $0.panel, title: $0.title) }
            + [.init(id: "pin", title: isPinned ? "Unpin" : "Pin open"), .init(id: "setup", title: "Setup"), .init(id: "quit", title: "Quit AI Notch")]
    }
}
