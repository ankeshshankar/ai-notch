import AppKit

/// The steps of a picture the main thread paints anew, such as the lines of a replay: 60 a second, one for every second
/// frame of a 120 Hz screen, so a step has 16.7 ms and all are the same time apart. Everything that takes part listens
/// here and moves in the same turn. It runs only while somebody listens.
///
/// A step is told how much time went by, never how many steps: a late one catches up.
@MainActor
final class DashPulse: NSObject {
    static let shared = DashPulse()
    static let rate = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
    private struct Listener { weak var who: AnyObject?; let step: (Double) -> Void }
    private var listeners: [Listener] = []
    private var link: CADisplayLink?, last = 0.0, frame = 1.0 / 120

    var isOn: Bool { link != nil }

    func add(_ who: AnyObject, step: @escaping (Double) -> Void) {
        listeners.removeAll { $0.who == nil || $0.who === who }
        listeners.append(Listener(who: who, step: step))
        if link == nil { start() }
    }
    func remove(_ who: AnyObject) {
        listeners.removeAll { $0.who == nil || $0.who === who }
        if listeners.isEmpty { stop() }
    }

    private func start() {
        guard let screen = NSApp?.keyWindow?.screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let made = screen.displayLink(target: self, selector: #selector(tick))
        made.preferredFrameRateRange = Self.rate
        made.add(to: .main, forMode: .common)
        link = made; last = 0; frame = 1 / Double(max(screen.maximumFramesPerSecond, 60))
        // A screen that was unplugged ticks no more.
        NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }
    private func stop() {
        link?.invalidate(); link = nil
        NotificationCenter.default.removeObserver(self, name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }
    @objc private func moved() { stop(); if !listeners.isEmpty { start() } }

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.targetTimestamp, passed = last == 0 ? 1.0 / 60 : min(max(now - last, 0), 0.25)
        last = now
        DashTurns.stepped(at: link.timestamp, frame: frame)
        listeners.removeAll { $0.who == nil }
        guard !listeners.isEmpty else { return stop() }
        for one in listeners { one.step(passed) }
    }
}
