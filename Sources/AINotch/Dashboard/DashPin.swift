import AppKit

/// "Keep the dashboard in front": over other apps' windows on the desktop it was pinned on, under the notch, Setup and the app's own
/// questions. The choice and the place the window was given are remembered; nothing opens by itself.
enum DashPin {
    static let key = "dashboard.pinned", placeKey = "dashboard.pinnedPlace"

    /// Over other apps' normal windows; the notch, Setup and the questions stand higher (`.notch`, `.aboveNotch`, a modal panel).
    static let level = NSWindow.Level.floating
    /// Pinned, the window belongs to its one desktop: neither on all of them nor brought along. Without a pin it comes to the desktop it is opened on.
    static func behaviour(_ isPinned: Bool) -> NSWindow.CollectionBehavior {
        isPinned ? [.managed, .participatesInCycle, .fullScreenPrimary] : [.moveToActiveSpace, .fullScreenPrimary]
    }
    /// Full screen wins: there the window is an ordinary one, and pinned again once it is back.
    @MainActor
    static func apply(_ isPinned: Bool, to window: NSWindow, isFullScreen: Bool) {
        let on = isPinned && !isFullScreen
        let level = on ? level : .normal, behaviour = behaviour(on)
        if window.level != level { window.level = level }
        if window.collectionBehavior != behaviour { window.collectionBehavior = behaviour }
    }

    /// The four-finger tap and the shortcut close a dashboard that is open; one pinned on another desktop is gone to instead.
    static func closes(isOpen: Bool, isPinned: Bool, isHere: Bool) -> Bool { isOpen && (!isPinned || isHere) }

    // MARK: The place

    /// Where the window was left, as it was left, when its bar can still be reached on some screen; else the nearest place
    /// on the nearest one. `screens` are the parts without the menu bar and the Dock.
    static func place(_ saved: NSRect, screens: [NSRect], smallest: NSSize) -> NSRect {
        guard !screens.isEmpty else { return saved }
        let bar = NSRect(x: saved.minX, y: saved.maxY - DashShellSize.bar, width: saved.width, height: DashShellSize.bar)
        let isReachable = screens.contains { s in
            let seen = s.intersection(bar)
            return seen.width >= 200 && seen.height >= DashShellSize.bar - 1
        }
        if isReachable { return saved }
        func away(_ s: NSRect) -> CGFloat {
            let dx = max(s.minX - saved.midX, 0, saved.midX - s.maxX), dy = max(s.minY - saved.midY, 0, saved.midY - s.maxY)
            return dx * dx + dy * dy
        }
        let s = screens.min { away($0) < away($1) } ?? screens[0]
        let w = max(min(saved.width, s.width), min(smallest.width, s.width)), h = max(min(saved.height, s.height), min(smallest.height, s.height))
        return NSRect(x: min(max(saved.minX, s.minX), s.maxX - w), y: min(max(saved.minY, s.minY), s.maxY - h), width: w, height: h)
    }

    static func save(_ frame: NSRect, _ defaults: UserDefaults = .standard) { defaults.set(NSStringFromRect(frame), forKey: placeKey) }
    static func saved(_ defaults: UserDefaults = .standard) -> NSRect? {
        guard let text = defaults.string(forKey: placeKey) else { return nil }
        let frame = NSRectFromString(text)
        return frame.width >= 100 && frame.height >= 100 ? frame : nil
    }
}
