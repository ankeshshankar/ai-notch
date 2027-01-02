import AppKit
import SwiftUI

// Part of `AINotch --dashboard-window-check`: the ten pages and their keys, Setup's button, the pin, and that nothing in the
// bar lies on anything else, in any width, on any page, with the search open or closed.
@MainActor enum DashHeaderCheck {
    typealias Say = (Bool, String) -> Void

    static func run(_ expect: Say) {
        keys(expect)
        pin(expect)
        looks(expect)
        places(expect)
        lines(expect)
    }

    // MARK: Names and keys

    private static func keys(_ expect: Say) {
        expect(DashTab.allCases.map(\.title) == ["Today", "Agents", "Pull requests", "Releases", "Production", "Issues", "Usage", "Tasks", "Code", "Machine"], "the ten tabs in order")
        expect(DashTab.allCases.map(\.key) == ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"], "a key for each of the ten")
        expect(DashTab.allCases.allSatisfy { DashTab(key: $0.key) == $0 }, "each key opens its tab")
        expect(["", "a", "10", ","].allSatisfy { DashTab(key: $0) == nil }, "no other key opens a tab")
        for (name, pane) in [("tasks", DashPane.tasks), ("background", .tasks), ("commands", .tasks), ("Code", .code), ("machine", .machine)] {
            expect(DashPane(rawValue: name) == pane, "--show-dashboard \(name) opens \(pane.title)")
        }
        expect(DashPane.tasks.title == "Background tasks", "the Tasks page's own heading")
        expect(Set(DashTab.allCases.map { "\($0.icon)" }).count == 10, "each tab has a picture of its own")
        // Setup opens at the page that fits.
        let fits: [(DashPane, SetupPage?)] = [(.tasks, .machine), (.machine, .machine), (.production, .production), (.pullRequests, .pullRequests), (.usage, .accounts), (.today, nil), (.agents, nil), (.builds, nil), (.health, nil), (.linear, nil), (.code, nil)]
        for (pane, page) in fits { expect(pane.setup == page, "Setup from \(pane.title)") }
        expect(fits.count == DashPane.allCases.count, "every page says where Setup opens")
        // The menu.
        NSApplication.shared.mainMenu = nil
        DashboardMenu.install(controller: .shared)
        let menus = NSApp.mainMenu?.items.compactMap(\.submenu) ?? [], all = menus.flatMap(\.items)
        func item(_ title: String) -> NSMenuItem? { all.first { $0.title == title } }
        let dashboard = menus.first { $0.title == "Dashboard" }?.items ?? []
        for tab in DashTab.allCases {
            expect(dashboard.contains { $0.title == tab.title && $0.keyEquivalent == tab.key && $0.keyEquivalentModifierMask == .command }, "the menu has \(tab.title) with Command-\(tab.key)")
        }
        expect(item("Setup\u{2026}")?.keyEquivalent == ",", "Command-comma is Setup")
        expect(item("Keep in Front") != nil, "the pin is in the menu")
        let used = all.filter { !$0.keyEquivalent.isEmpty }.map { "\($0.keyEquivalentModifierMask.rawValue) \($0.keyEquivalent)" }
        expect(Set(used).count == used.count, "no key is used twice in the menu")
    }

    // MARK: Who looks at the scans

    private static func looks(_ expect: Say) {
        for pane in DashPane.allCases {
            let seen = DashboardController.looks(at: pane, isSeen: true), hidden = DashboardController.looks(at: pane, isSeen: false)
            expect(seen.tasks == (pane == .tasks) && seen.machine == (pane == .machine), "\(pane.title) in sight looks at its own scan alone")
            expect(seen.pulls == (pane == .pullRequests) && seen.today == (pane == .today), "\(pane.title) in sight: old review lists are read for Today and Pull requests alone")
            expect(hidden == (false, false, false, false), "\(pane.title) out of sight looks at no scan and reads no list")
        }
    }

    // MARK: The pin

    private static func pin(_ expect: Say) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
        DashboardController.configure(window)
        let plain = (window.level, window.collectionBehavior)
        DashPin.apply(true, to: window, isFullScreen: false)
        expect(window.level == .floating && window.level > .normal, "pinned: over other apps' windows")
        expect(window.level < .notch && window.level < .aboveNotch && window.level < .modalPanel, "pinned: under the notch, Setup and a question")
        expect(window.collectionBehavior.isDisjoint(with: [.canJoinAllSpaces, .moveToActiveSpace]), "pinned: on its own desktop only")
        expect(DashPin.closes(isOpen: true, isPinned: true, isHere: true) && !DashPin.closes(isOpen: true, isPinned: true, isHere: false), "pinned on another desktop: the tap goes there and closes nothing")
        expect(DashPin.closes(isOpen: true, isPinned: false, isHere: false) && !DashPin.closes(isOpen: false, isPinned: true, isHere: false), "without the pin the tap closes an open one, and opens a closed one")
        expect(window.collectionBehavior.contains(.fullScreenPrimary), "pinned: full screen still works")
        DashPin.apply(true, to: window, isFullScreen: true)
        expect((window.level, window.collectionBehavior) == plain, "full screen wins over the pin")
        DashPin.apply(true, to: window, isFullScreen: false)
        expect(window.level == .floating, "after full screen it is pinned again")
        DashPin.apply(false, to: window, isFullScreen: false)
        expect((window.level, window.collectionBehavior) == plain, "without the pin it is an ordinary window")

        // The place, after a restart and with other screens.
        let screen = NSRect(x: 0, y: 70, width: 1512, height: 870), right = NSRect(x: 1512, y: 0, width: 1920, height: 1055), smallest = NSSize(width: 980, height: 620)
        func placed(_ r: NSRect, _ screens: [NSRect]) -> NSRect { DashPin.place(r, screens: screens, smallest: smallest) }
        let kept = NSRect(x: 200, y: 120, width: 1100, height: 700), far = NSRect(x: 2000, y: 200, width: 1300, height: 800)
        expect(placed(kept, [screen]) == kept, "the place the user gave it")
        expect(placed(far, [screen, right]) == far, "on a second screen too")
        let back = placed(far, [screen])
        expect(screen.contains(back) && back.size == far.size, "the second screen is gone: back on the one that is there, as large as it was (\(back))")
        let wide = placed(NSRect(x: 1700, y: 100, width: 1900, height: 1000), [screen])
        expect(screen.contains(wide), "too large for the screen that is left: it fits (\(wide))")
        let half = NSRect(x: -700, y: 120, width: 1100, height: 700)
        expect(placed(half, [screen]) == half, "partly off the screen, as the user left it")
        let lost = placed(NSRect(x: 200, y: 900, width: 1100, height: 700), [screen])
        expect(screen.contains(lost), "a bar nobody can reach comes back (\(lost))")
        expect(placed(kept, []) == kept, "no screen at all: nothing to do")
        let name = "AINotch.pin-check", defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        expect(DashPin.saved(defaults) == nil, "no place before one was given")
        DashPin.save(far, defaults)
        expect(DashPin.saved(defaults) == far, "the place is remembered")
        defaults.set("nonsense", forKey: DashPin.placeKey)
        expect(DashPin.saved(defaults) == nil, "a place that cannot be read is none")
        defaults.removePersistentDomain(forName: name)
    }

    // MARK: Places in the bar

    private final class Shown: ObservableObject { @Published var pane = DashPane.today; @Published var query = ""; @Published var isPinned = false; var pressed: [String] = [] }
    private struct Host: View {
        @ObservedObject var shown: Shown
        var body: some View {
            DashShell {
                DashBar(pane: shown.pane, counts: full, width: $0, prompt: DashBarWords.prompt(shown.pane), query: $shown.query, pick: { [shown] in shown.pane = $0.panes[0] },
                        isPinned: shown.isPinned, pin: { [shown] in shown.isPinned.toggle() }, setup: { [shown] in shown.pressed.append("setup") }) {
                    if shown.pane == .agents { AgentsLookSwitch(look: .constant(.list)) }
                    if shown.pane == .usage { UsageMeasureSwitch(measure: .constant(.cost)) }
                }
            } page: { Color.clear }
        }
        /// Every page with a count, and long ones.
        private var full: DashCounts { DashCounts(needsYou: 12, agents: 40, pullRequests: 23, tasks: 400, memory: .critical) }
    }

    private static func places(_ expect: Say) {
        PagesLiveCheck.begin()
        NSApplication.shared.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(true), with: "AXEnhancedUserInterface")
        for w in [CGFloat(980), 1100, 1240, 1440, 1920] {
            let shown = Shown(), stage = PagesLiveCheck.Stage(Host(shown: shown), CGSize(width: w, height: 700)), plan = DashNavPlan.make(w), isBig = DashShellSize.isBig(w)
            for tab in DashTab.allCases {
                expect(DKFit.width(tab.title, DashNavPlan.fontSize(isBig: isBig), .semibold) <= plan.frame(tab).width, "\(Int(w)): \(tab.title) fits its place")
                expect(abs(DashShellSize.middle(tab, w) - plan.frame(tab).midX) < 0.01, "\(Int(w)): the middle of \(tab.title)")
            }
            for isOpen in [false, true] {
                shown.query = isOpen ? "deploy" : ""
                for pane in DashPane.allCases {
                    shown.pane = pane
                    stage.settle(pane == .today ? 12 : 3)
                    let at = "\(Int(w)) \(pane.title)\(isOpen ? ", search open" : "")", tree = stage.tree().filter { $0.frame.minY < DashShellSize.bar && $0.frame.height < 60 }
                    func named(_ words: String) -> CGRect? { tree.first { $0.label == words && !$0.role.isEmpty }?.frame }
                    var parts: [(name: String, frame: CGRect)] = []
                    func add(_ name: String, _ frame: CGRect?) { if let frame { parts.append((name, frame)) } else { expect(false, "\(at): \(name) is there") } }
                    for tab in DashTab.allCases { add(tab.title, tree.first { $0.role == "AXButton" && $0.label == tab.title }?.frame) }
                    add("search", isOpen ? tree.first { $0.label == "Search" && $0.frame.width > 100 }?.frame : named("Search"))
                    add("pin", named(DashBar<EmptyView>.pinWords.off)); add("Setup", named("Setup (\u{2318},)"))
                    if !isOpen, pane == .agents { add("the switch", named("Show agents as")) }
                    if !isOpen, pane == .usage { add("the switch", named("Show usage as")) }
                    for (i, a) in parts.enumerated() {
                        expect(a.frame.width > 20 && a.frame.minX >= DashShellSize.buttons - 0.5 && a.frame.maxX <= w - 8, "\(at): \(a.name) is right of the window's buttons and in the window (\(a.frame))")
                        for b in parts[(i + 1)...] where a.frame.insetBy(dx: 0.5, dy: 0.5).intersects(b.frame) { expect(false, "\(at): \(a.name) and \(b.name) lie on each other (\(a.frame), \(b.frame))") }
                    }
                    for tab in DashTab.allCases {
                        if let f = parts.first(where: { $0.name == tab.title })?.frame { expect(abs(f.midX - DashShellSize.middle(tab, w)) < 1, "\(at): \(tab.title) stands where the plan says (\(f.midX))") }
                    }
                }
            }
            if w == 980 {
                // Used as a person does.
                shown.query = ""; shown.pane = .today; stage.settle()
                stage.click(CGPoint(x: DashShellSize.middle(.machine, w), y: 30))
                expect(shown.pane == .machine, "a click opens the last page")
                let right = w - DashNavPlan.edge - DashNavPlan.button / 2
                stage.click(CGPoint(x: right, y: 28))
                expect(shown.pressed == ["setup"], "a click on the gear opens Setup")
                stage.click(CGPoint(x: right - DashNavPlan.button - DashNavPlan.near, y: 28))
                expect(shown.isPinned, "a click on the pin keeps the window in front")
                expect(stage.tree().contains { $0.label == DashBar<EmptyView>.pinWords.on && $0.isOn }, "the pin says that it is on")
            }
            stage.close()
        }
    }

    // MARK: No line across the top

    /// Every page in its window, large and small, dark and light: nothing thin runs across the window between the tabs and the
    /// page's own words. (The week's limit used to, on every page; now it stands on Usage and in the notch.)
    private static func lines(_ expect: Say) {
        DashboardPreview.register()
        guard let window = DashRender.pages["window"] else { return expect(false, "the whole window can be drawn") }
        for (size, light) in [(CGSize(width: 1658, height: 935), false), (CGSize(width: 980, height: 620), false), (CGSize(width: 980, height: 620), true)] {
            for pane in DashPane.allCases {
                let at = "\(Int(size.width))\(light ? ", light" : ""), \(pane.title)"
                guard let picture = DashRender.draw(window(["--pane", pane.rawValue]), size: size, light: light, turns: 8) else { expect(false, "\(at): drawn"); continue }
                let line = thinLine(in: picture)
                expect(line == nil, "\(at): a thin line runs across the top, \(line.map { "\($0)" } ?? "") points down")
            }
            // The rule sees a line as faint as the old one.
            let old = ZStack(alignment: .top) { window(["--pane", DashPane.machine.rawValue]); Capsule().fill(Color.primary.opacity(0.13)).frame(height: 3).padding(.horizontal, 20).offset(y: 62) }
            expect(DashRender.draw(AnyView(old), size: size, light: light, turns: 8).flatMap(thinLine) != nil, "\(Int(size.width))\(light ? ", light" : ""): a thin line would be seen")
        }
    }

    /// How far down the first line stands that is at most 5 points thick and covers more than half of the width. Looks at the
    /// strip between the tabs and where the first card of a page begins.
    private static func thinLine(in picture: NSBitmapImageRep) -> CGFloat? {
        guard let data = picture.bitmapData, picture.samplesPerPixel >= 3, picture.bitsPerSample == 8 else { return 0 }
        let k = Int((CGFloat(picture.pixelsWide) / picture.size.width).rounded()), across = stride(from: 24 * k, to: picture.pixelsWide - 24 * k, by: 3 * k)
        func light(_ x: Int, _ y: Int) -> Int { let at = data + y * picture.bytesPerRow + x * picture.samplesPerPixel; return Int(at[0]) + Int(at[1]) + Int(at[2]) }
        for y in (50 * k)..<(88 * k) {
            let on = across.count { x in
                let here = light(x, y), up = here - light(x, y - 5 * k), down = here - light(x, y + 5 * k)
                return min(abs(up), abs(down)) > 18 && (up > 0) == (down > 0)
            }
            if on * 2 > across.underestimatedCount { return CGFloat(y) / CGFloat(k) }
        }
        return nil
    }
}
