import AppKit
import SwiftUI

/// `--board-bench`: the dashboard's timings on sample data, drawn offscreen (never on a screen): open to first
/// frame, a switch to each page, and the CPU time of a burst of model publishes and of 10 s idle, open and closed.
/// Dev only; prints one line per measurement.
@MainActor
enum BoardBench {
    /// Only the unused App tab still counts here; it goes with that view.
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
        let size = NSSize(width: 1440, height: 900)
        let state = DashboardState()
        var model: ReleaseBoardModel!
        var host: NSHostingView<AnyView>!
        var window: NSWindow!
        func frame() {
            // Layout and the display-list update, not the rasteriser: in the app the GPU does that.
            host.layoutSubtreeIfNeeded()
            CATransaction.flush()
        }
        let first = ms {
            model = ReleaseBoardModel(board: board, sessions: nil, builds: nil, reviews: nil, prod: nil, fixture: true)
            model.open()
            host = NSHostingView(rootView: AnyView(DashboardRoot(model: model, board: board, state: state).frame(width: size.width, height: size.height).environment(\.colorScheme, .dark)))
            host.frame = NSRect(origin: .zero, size: size)
            window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = host
            frame()
        }
        say(String(format: "open_to_first_frame_ms\t%.1f", first))
        spin(0.5)
        for pane in DashPane.allCases.filter({ $0 != state.pane }) + [state.pane] {
            let first = ms { state.pane = pane; frame() }
            spin(0.4)
            say(String(format: "page_switch_ms\t%@\t%.1f", pane.rawValue, first))
        }

        // 30 store ticks (a rebuild each, no data change) while the board is open (what sessions, builds and prod do).
        let cpuBefore = cpu()
        let burst = ms {
            for _ in 0..<30 {
                model.rebuild()
                spin(0.02)
            }
        }
        spin(0.6)
        say(String(format: "publish_burst\t30 rebuilds\tcpu_ms=%.0f\twall_ms=%.0f", (cpu() - cpuBefore) * 1000, burst))

        // Idle with the board open for 10 s: the timers and animations alone.
        let idleCPU = cpu()
        spin(10)
        say(String(format: "open_idle_10s\tcpu_ms=%.0f", (cpu() - idleCPU) * 1000))
        model.closed()
        let closedCPU = cpu()
        spin(10)
        say(String(format: "closed_idle_10s\tcpu_ms=%.0f", (cpu() - closedCPU) * 1000))
        exit(0)
    }
}
