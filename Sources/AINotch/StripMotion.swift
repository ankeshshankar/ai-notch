import AppKit
import QuartzCore
import SwiftUI

// The collapsed strip's own motion: the pet (Pet.swift) moves on Core Animation layers, which the
// render server plays at no more than 30 fps. Nothing in the app runs per frame. Every animation
// is removed, not hidden, while the screen is locked, the display sleeps, or the strip's window is
// not visible; under Reduce Motion the pet stays in its still pose.

enum StripMotion {
    /// Whether the strip is meant to move: calm off, and Reduce Motion off.
    static func animated(calm: Bool, reduceMotion: Bool) -> Bool { !calm && !reduceMotion }

    /// Whether a layer actually runs its animation right now.
    static func runs(animated: Bool, suspended: Bool, visible: Bool) -> Bool { animated && !suspended && visible }
}

// MARK: The gate

/// Locked screen and sleeping display, as one flag the layers watch.
@MainActor
enum MotionGate {
    static let changed = Notification.Name("ainotch.motion-gate-changed")
    private(set) static var suspended = BuildPolling.isScreenLocked
    private static var observers: [Any] = []

    static func start() {
        guard observers.isEmpty else { return }
        func set(_ value: Bool) {
            guard value != suspended else { return }
            suspended = value
            NotificationCenter.default.post(name: changed, object: nil)
        }
        let distributed = DistributedNotificationCenter.default()
        let workspace = NSWorkspace.shared.notificationCenter
        observers = [
            distributed.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { _ in MainActor.assumeIsolated { set(true) } },
            distributed.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { _ in MainActor.assumeIsolated { set(false) } },
            workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { set(true) } },
            workspace.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { set(BuildPolling.isScreenLocked) } },
        ]
    }
}

/// A layer host that plays only while the gate lets it, and takes the animations off otherwise.
@MainActor
class GatedLayerView: NSView {
    var animated = false { didSet { if animated != oldValue { refresh() } } }
    private var tokens: [Any] = []
    var playing = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        MotionGate.start()
        tokens.append(NotificationCenter.default.addObserver(forName: MotionGate.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        })
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    isolated deinit { tokens.forEach { NotificationCenter.default.removeObserver($0) } }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        for token in windowTokens { NotificationCenter.default.removeObserver(token) }
        windowTokens = []
        if let window {
            windowTokens.append(NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
        refresh()
    }

    override func viewDidHide() { super.viewDidHide(); refresh() }
    override func viewDidUnhide() { super.viewDidUnhide(); refresh() }

    private var windowTokens: [Any] = []

    var visible: Bool {
        guard let window else { return false }
        return window.occlusionState.contains(.visible) && !isHiddenOrHasHiddenAncestor
    }

    func refresh() {
        let should = StripMotion.runs(animated: animated, suspended: MotionGate.suspended, visible: visible)
        if should { play() } else if playing || layer?.animationKeys()?.isEmpty == false { stop() }
        playing = should
    }

    func play() {}
    func stop() {}
}
