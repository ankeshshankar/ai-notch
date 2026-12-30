import AppKit
import SwiftUI

/// `AINotch --pull-request-page-cpu`: what the open page costs this process, on made-up data in a window far off the
/// screen: still, then with every store it watches saying "changed" once a second, which is what the running app does.
/// Needs the review preview's folders in the environment (see scripts/dev/README.md); asks Bitbucket nothing.
@MainActor
enum PullRequestDetailCost {
    static let seconds = 20.0

    static func run() -> Int32 {
        guard let made = PRReviewDev.previewModel(["--pull-request-page-cpu"]) else { return 2 }
        // The fixtures name no run: without one the page would have no steps to draw.
        made.list.prs = made.list.prs.map { pr in
            var pr = pr
            pr.build?.pipeline = PipelineRef(workspace: "acme", repo: pr.ref.repo, number: 7)
            return pr
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let runs = PullRequestRunReader(get: { url, _ in answer(url) })
        let model = PRReviewWindowModel(store: made.store, list: made.list, runs: runs, defaults: PRReviewDev.previewDefaults())
        model.selected = (made.list.prs.first { $0.build?.state == .failed } ?? made.list.prs.first { $0.build?.state.isActive == false })?.id
        let size = NSSize(width: 1320, height: 860)
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20000, y: -20000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: PullRequestDetailPage(model: model, canGoBack: true) {}.frame(width: size.width, height: size.height))
        window.orderFrontRegardless()
        spin(4)
        func steps() -> Int { model.current.flatMap { runs.run($0) }?.steps.count ?? 0 }
        let tick = { model.store.objectWillChange.send(); model.list.objectWillChange.send(); model.objectWillChange.send(); runs.objectWillChange.send() }
        var worst = 0.0, read = steps()
        let still = share {}, finished = share(tick)
        print(String(format: "finished run, %d steps: still %.2f%%, a change every second %.2f%% of one core", read, still, finished))
        worst = max(still, finished)
        if let going = made.list.prs.first(where: { $0.build?.state.isActive == true })?.id {
            model.selected = going
            spin(4)
            read = min(read, steps())
            let live = share(tick)
            print(String(format: "running, %d steps: a change every second %.2f%% of one core", steps(), live))
            worst = max(worst, live)
        }
        return read > 0 && worst < 5 ? 0 : 1
    }

    /// Bitbucket's answers for a run with six steps, one of them failed.
    nonisolated private static func answer(_ url: URL) -> BitbucketAnswer {
        let path = url.path
        func json(_ value: Any) -> BitbucketAnswer {
            .response((try? JSONSerialization.data(withJSONObject: value)) ?? Data(), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        if path.hasSuffix("/steps") || path.hasSuffix("/steps/") {
            let names = ["Install packages", "Lint", "Type check", "Unit tests", "Build the app", "Bundle check"]
            return json(["values": names.enumerated().map { i, name -> [String: Any] in
                ["uuid": "{step-\(i)}", "name": name, "started_on": "2026-01-01T10:0\(i):00+00:00", "completed_on": "2026-01-01T10:0\(i):40+00:00",
                 "state": ["name": "COMPLETED", "result": ["name": i == 3 ? "FAILED" : "SUCCESSFUL"]]]
            }])
        }
        if path.hasSuffix("/pipelines") || path.hasSuffix("/pipelines/") { return json(["values": (0..<3000).map { ["uuid": "{run}", "build_number": $0] as [String: Any] }]) }
        if path.contains("/test_cases") { return json(["values": [["name": "finds a guest by phone", "status": "FAILED"]]]) }
        return .response(Data("Expected 1 guest, received 0\n".utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }

    private static func share(_ tick: () -> Void) -> Double {
        let before = used(), from = Date()
        while Date().timeIntervalSince(from) < seconds { tick(); spin(1) }
        return (used() - before) / Date().timeIntervalSince(from) * 100
    }

    private static func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

    private static func used() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
    }
}
