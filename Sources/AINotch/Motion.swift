import AppKit
import SwiftUI

// How things move outside the studio (which has its own springs, StudioEngine): the animations, Reduce Motion, and the
// gate that holds everything still while nobody can see it.

/// The system's Reduce Motion setting, live.
@MainActor
final class MotionPrefs: ObservableObject {
    static let shared = MotionPrefs()
    /// Set by the checks only.
    @Published var reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    private var observer: Any?

    private init() {
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                if now != self.reduce { self.reduce = now }
            }
        }
    }
}

/// Animations that honour Reduce Motion: nil (an instant change) when the system asks for less.
@MainActor
enum Motion {
    static var reduce: Bool { MotionPrefs.shared.reduce }
    private static func unlessReduced(_ animation: Animation) -> Animation? { reduce ? nil : animation }

    /// Another page, another size, another panel, a section that opens, a list that changes.
    static var reshape: Animation? { unlessReduced(.spring(duration: 0.36, bounce: 0.08)) }
    /// A button going down and coming back.
    static var press: Animation? { unlessReduced(.spring(duration: 0.18, bounce: 0)) }
    /// How small a pressed button gets.
    static var pressed: CGFloat { reduce ? 1 : 0.97 }

    static func ease(_ duration: Double) -> Animation? { unlessReduced(.easeOut(duration: duration)) }
    static func easeInOut(_ duration: Double) -> Animation? { unlessReduced(.easeInOut(duration: duration)) }

    /// A page: it comes in a moment after the one before it starts to go.
    static var content: AnyTransition {
        .asymmetric(insertion: reduce ? .opacity.animation(.easeOut(duration: 0.12)) : AnyTransition(ContentIn()).animation(.easeOut(duration: 0.18).delay(0.05)),
                    removal: .opacity.animation(.easeIn(duration: reduce ? 0.08 : 0.10)))
    }
    /// A row that appears: slides in from the top, or only fades under Reduce Motion.
    static var rowIn: AnyTransition { reduce ? .opacity : .move(edge: .top).combined(with: .opacity) }
    /// A row of a list (build, pull request, deploy) that appears or goes.
    static var listRow: AnyTransition { .asymmetric(insertion: rowIn, removal: .opacity) }

    private struct ContentIn: Transition {
        func body(content: Content, phase: TransitionPhase) -> some View {
            content.opacity(phase.isIdentity ? 1 : 0).offset(y: phase.isIdentity ? 0 : -6).blur(radius: phase.isIdentity ? 0 : 4)
        }
    }

    // For the Release board, which has its own values.
    static func spring(_ response: Double, _ damping: Double) -> Animation? { unlessReduced(.spring(response: response, dampingFraction: damping)) }
}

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
