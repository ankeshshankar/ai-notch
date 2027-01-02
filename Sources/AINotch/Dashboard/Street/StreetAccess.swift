import AppKit
import SwiftUI

/// What VoiceOver reads on the street, in the order of the page: the notice, what needs you, the agents with the opened one,
/// background tasks, what is to be reviewed, production and releases, and the time shown.
@MainActor final class StreetAccess {
    private unowned let host: StreetHost
    private var spots: [String: StreetSpot] = [:], groups: [String: StreetSpot] = [:]

    init(_ host: StreetHost) { self.host = host }

    func children() -> [Any] {
        guard let input = host.input else { return [] }
        let e = host.engine
        var all: [Any] = [], used = Set<String>()
        func spot(_ id: String, _ label: String, _ box: @escaping () -> CGRect, role: NSAccessibility.Role = .button, press: (() -> Void)? = nil) -> StreetSpot {
            used.insert(id)
            let s = spots[id] ?? StreetSpot()
            spots[id] = s
            s.host = host; s.box = box; s.press = press
            s.setAccessibilityRole(role)
            s.setAccessibilityLabel(label)
            return s
        }
        func group(_ name: String, _ items: [Any]) {
            guard !items.isEmpty else { return }
            let g = groups[name] ?? StreetSpot()
            groups[name] = g
            g.host = host
            g.setAccessibilityRole(.group)
            g.setAccessibilityLabel(name)
            g.setAccessibilityParent(host)
            var box = CGRect.null
            for i in items {
                if let s = i as? StreetSpot { s.setAccessibilityParent(g); box = box.union(s.box()) } else if let p = i as? NSView { p.setAccessibilityParent(g); box = box.union(p.convert(p.bounds, to: host)) }
            }
            g.box = { box }
            g.setAccessibilityChildren(NSAccessibility.unignoredChildren(from: items))
            all.append(g)
        }
        func said(_ t: StreetHost.Target) -> String? { host.tag(t).map { ([$0.title] + $0.lines).filter { !$0.isEmpty && !$0.hasPrefix("Press to") }.joined(separator: ", ") } }

        if let note = host.spokenNotice { group("Notice", [note]) }

        var needs: [Any] = host.spokenCards.flatMap(\.pieces)
        if needs.isEmpty, input.snapshot.needs.isEmpty, input.snapshot.hasLanes { needs = [spot("calm", "Nothing needs you", { CGRect(x: 14, y: e.counterY - 60, width: 200, height: 40) }, role: .staticText)] }
        let more = input.snapshot.needs.count - 2
        if more > 0 { needs.append(spot("more", "\(more) more wait\(more == 1 ? "s" : "") behind these", { CGRect(x: 14, y: e.counterY - 60, width: 200, height: 40) }, role: .staticText)) }
        group("Needs you", needs)

        var agents: [Any] = [], turns = host.spokenTurns
        if let b = turns.before { agents.append(b); turns.before = nil }
        for h in e.houses where h.up.t > 0 {
            let id = h.id, isOpen = e.selected == id
            guard let words = said(.house(id)) else { continue }
            let s = spot("house " + id, words, { CGRect(x: h.X - h.W / 2, y: e.topY, width: h.W, height: e.floorY - e.topY) }) { [weak host] in host?.press(.house(id)) }
            s.setAccessibilityHelp(isOpen ? "Closes it" : "Shows its steps and files")
            s.setAccessibilityExpanded(isOpen)
            agents.append(s)
            if isOpen { agents += host.spokenHouse }
        }
        if let a = turns.after { agents.append(a) }
        if let r = host.spokenRuns { agents.append(r) }
        group("Agents", agents)

        group("Background tasks", e.reels.compactMap { r in
            guard let words = said(.reel(r.data.id)) else { return nil }
            let by = input.snapshot.tasks.first { $0.id == r.data.id }.map { ", started by \($0.chat)" } ?? "", id = r.data.id
            return spot("reel " + id, words + by, { [weak host] in host?.box(of: r) ?? .zero }) { [weak host] in host?.press(.reel(id)) }
        })

        var review: [Any] = e.parcels.filter { !$0.isOut }.compactMap { p in
            guard let words = said(.parcel(p.data.id)) else { return nil }
            let id = p.data.id
            return spot("parcel " + id, (p.data.isRest ? "" : p.data.isLetter ? "Open " : "Review ") + words, { let w = min(80, e.shelf.step); return CGRect(x: (p.x?.x ?? 0) - w / 2, y: e.counterY - 42, width: w, height: e.shelf.isNamed ? 80 : 50) }) { [weak host] in host?.press(.parcel(id)) }
        }
        if e.scene.reviews != .never, e.scene.reviews != .off, let words = said(.pile) {
            review.append(spot("pile", input.snapshot.waitingOnOthers.map { "Waiting on others, \($0)" } ?? words, { CGRect(x: e.pilePlace - 20, y: e.counterY - 42, width: 40, height: e.shelf.isNamed ? 80 : 50) }) { [weak host] in host?.press(.pile) })
        }
        group("To review", review)

        var out: [Any] = []
        if let words = said(.light) { out.append(spot("light", words, { [weak host] in CGRect(x: e.lightX - 20, y: (host?.engine.size.lamp ?? 0) - 16, width: 40, height: 60) }) { [weak host] in host?.press(.light) }) }
        for r in input.snapshot.releases { if let words = said(.release(r.id)) { let id = r.id; out.append(spot("release " + id, words, { CGRect(x: e.lightX - 20, y: e.topY, width: 40, height: e.nowY - e.topY) }) { [weak host] in host?.press(.release(id)) }) } }
        group("Production and releases", out)

        group("Time shown", [host.spokenRange])
        spots = spots.filter { used.contains($0.key) }
        return all
    }

    /// Something new needs you, or a source answers again: said once, and the place VoiceOver is at stays.
    func tell(_ was: TodaySnapshot, _ next: TodaySnapshot, now: Double) {
        guard NSWorkspace.shared.isVoiceOverEnabled, let window = host.window, window.occlusionState.contains(.visible) else { return }
        let old = Set(was.needs.map(\.id))
        guard let one = next.needs.first(where: { !old.contains($0.id) }) else { return }
        NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [.announcement: "Needs you. " + StreetCard(one, now: now).spoken, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }
}

/// One thing of the picture for VoiceOver: where it stands, and what a press does.
final class StreetSpot: NSAccessibilityElement {
    weak var host: StreetHost?
    var box: () -> CGRect = { .zero }, press: (() -> Void)?

    override func accessibilityFrame() -> NSRect { host.map { NSAccessibility.screenRect(fromView: $0, rect: box().intersection($0.bounds)) } ?? .zero }
    override func accessibilityPerformPress() -> Bool { guard let press else { return false }; press(); return true }
    override func isAccessibilityElement() -> Bool { true }
}
