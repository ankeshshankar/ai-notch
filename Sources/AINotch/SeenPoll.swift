import Combine
import Foundation

/// A read that repeats for something on screen. It runs while that is open and can be seen, waits while other
/// windows cover it completely, and runs once at the moment it can be seen again.
@MainActor
final class SeenPoll {
    private let every: Double
    private let read: () -> Void
    private var timer: Timer?
    private var seen: AnyCancellable?

    init(every: Double, read: @escaping () -> Void) { self.every = every; self.read = read }

    var isRunning: Bool { timer != nil }

    /// `visible` says now, and again at every change, whether it can be seen.
    func open(while visible: some Publisher<Bool, Never>) {
        close()
        seen = visible.removeDuplicates().sink { [weak self] on in MainActor.assumeIsolated { self?.run(on) } }
    }

    func close() { seen = nil; run(false) }

    private func run(_ on: Bool) {
        timer?.invalidate()
        timer = nil
        guard on else { return }
        read()
        timer = Timer.scheduledTimer(withTimeInterval: every, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.read() } }
        timer?.tolerance = every / 10
    }
}
