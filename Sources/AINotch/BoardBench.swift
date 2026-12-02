import AppKit
import SwiftUI

/// `--board-bench`: the release board's timings on sample data, drawn offscreen (never on a screen):
/// open to first frame, a tab switch, and a burst of model publishes with the number of body
/// evaluations and the CPU time they cost. Dev only; prints one line per measurement.
@MainActor
enum BoardBench {
    nonisolated(unsafe) static var bodies = 0

    private static func say(_ text: String) { FileHandle.standardError.write(Data((text + "\n").utf8)) }

    private static func cpu() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
    }

    private static func ms(_ block: () -> Void) -> Double {
        let start = DispatchTime.now().uptimeNanoseconds
        block()
        return Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
    }

    /// Lets the run loop turn so SwiftUI's own updates and animations run.
    private static func spin(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    static func run() {
        NSApp.setActivationPolicy(.accessory)
        let board = ReleaseBoardStore(fixture: true)
        let size = NSSize(width: 1800, height: 1130)
        var model: ReleaseBoardModel!
        var host: NSHostingView<AnyView>!
        var window: NSWindow!
        func frame() {
            // Layout and the display-list update, not the rasteriser: cacheDisplay draws the panel's
            // 40 pt shadow on the CPU (seconds), where the app has the GPU do it.
            host.layoutSubtreeIfNeeded()
            CATransaction.flush()
        }
        let first = ms {
            model = ReleaseBoardModel(board: board, sessions: nil, builds: nil, reviews: nil, prod: nil, fixture: true)
            model.open()
            host = NSHostingView(rootView: AnyView(ReleaseBoardView(model: model, board: board).frame(width: size.width, height: size.height).environment(\.colorScheme, .dark)))
            host.frame = NSRect(origin: .zero, size: size)
            window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = host
            frame()
        }
        say(String(format: "open_to_first_frame_ms\t%.1f", first))
        spin(0.5)
        var switches: [Double] = []
        for tab in [BoardTab.app, .releases, .app, .releases] {
            switches.append(ms { model.setTab(tab); frame() })
            spin(0.2)
        }
        say(String(format: "tab_switch_ms\t%.1f\t(mean of %d)", switches.reduce(0, +) / Double(switches.count), switches.count))

        // 30 store ticks (a rebuild each, no data change) while the board is open (what sessions, builds and prod do).
        let bodiesBefore = bodies, cpuBefore = cpu()
        let burst = ms {
            for _ in 0..<30 {
                model.rebuild()
                spin(0.02)
            }
        }
        spin(0.6)
        say(String(format: "publish_burst\t30 rebuilds\tbodies=%d\tcpu_ms=%.0f\twall_ms=%.0f", bodies - bodiesBefore, (cpu() - cpuBefore) * 1000, burst))

        // Idle with the board open for 10 s: the timers and animations alone.
        let idleBodies = bodies, idleCPU = cpu()
        spin(10)
        say(String(format: "open_idle_10s\tbodies=%d\tcpu_ms=%.0f", bodies - idleBodies, (cpu() - idleCPU) * 1000))
        model.closed()
        let closedBodies = bodies, closedCPU = cpu()
        spin(10)
        say(String(format: "closed_idle_10s\tbodies=%d\tcpu_ms=%.0f", bodies - closedBodies, (cpu() - closedCPU) * 1000))
        exit(0)
    }
}
