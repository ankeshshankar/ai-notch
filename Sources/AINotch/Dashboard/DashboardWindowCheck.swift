import AppKit

// `AINotch --dashboard-window-check`: the dashboard window's behaviour flags, on a window that is never shown (nothing
// is put on the screen and no full-screen change is made). The green button needs `.fullScreenPrimary` on a titled,
// resizable window; `.fullScreenAuxiliary` (what it had) only zooms. `show()` still moves the window to the active Space.
enum DashboardWindowCheck {
    static func runIfAsked(_ arguments: [String]) {
        DashRender.runIfAsked(arguments)      // the kit's and the pages' pictures and checks (Kit/DashKitCheck.swift)
        if arguments.contains("--production-check") { exit(MainActor.assumeIsolated { ProductionCheck.run() }) }
        if arguments.contains("--checks-page-check") { exit(MainActor.assumeIsolated { ChecksPageCheck.run() }) }
        if arguments.contains("--pages-bench") { exit(MainActor.assumeIsolated { PagesBench.run(arguments) }) }
        if arguments.contains("--tasks-page-check") { exit(MainActor.assumeIsolated { TasksPageCheck.run() }) }
        if arguments.contains("--code-page-check") { exit(MainActor.assumeIsolated { CodePageCheck.run() }) }
        if arguments.contains("--machine-page-check") { exit(MainActor.assumeIsolated { MachinePageCheck.run() }) }
        if arguments.contains("--usage-check") { exit(MainActor.assumeIsolated { UsagePageCheck.run() }) }
        if arguments.contains("--pull-requests-check") { exit(MainActor.assumeIsolated { PullRequestsCheck.run() }) }
        if arguments.contains("--pull-request-page-cpu") { exit(MainActor.assumeIsolated { PullRequestDetailCost.run() }) }
        if arguments.contains("--pull-request-page-check") { exit(MainActor.assumeIsolated { PullRequestDetailCheck.run() }) }
        if arguments.contains("--issues-bench") { MainActor.assumeIsolated { IssuesBench.run() } }
        BandCheck.runIfAsked(arguments)
        PagesLiveCheck.runIfAsked(arguments)
        PagesLiveBench.runIfAsked(arguments)
        if arguments.contains("--issues-check") { exit(MainActor.assumeIsolated { IssuesCheck.run() }) }
        guard arguments.contains("--dashboard-window-check") else { return }
        exit(MainActor.assumeIsolated { run() })
    }

    @MainActor
    static func run() -> Int32 {
        var failures = 0
        func expect(_ condition: Bool, _ what: String) {
            if !condition { failures += 1; print("FAIL: \(what)") }
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
        DashboardController.configure(window)
        expect(window.collectionBehavior.contains(.fullScreenPrimary), "full screen primary: the green button opens a Space")
        expect(!window.collectionBehavior.contains(.fullScreenAuxiliary), "not full screen auxiliary (that only zooms)")
        expect(!window.collectionBehavior.contains(.fullScreenNone), "not full screen none")
        expect(window.collectionBehavior.contains(.moveToActiveSpace), "show() still brings the window to the active Space")
        expect(window.styleMask.isSuperset(of: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]), "titled, closable, resizable window")
        let setup = NSWindow(contentRect: .zero, styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        setup.collectionBehavior = [.fullScreenPrimary]
        expect(window.collectionBehavior.contains(setup.collectionBehavior), "the same full-screen flag as the Setup window")
        let wide = DashboardController.usualPlace(on: NSRect(x: 0, y: 42, width: 1800, height: 1088)), small = NSRect(x: 0, y: 70, width: 1440, height: 797)
        expect(wide == NSRect(x: 71, y: 118.5, width: 1658, height: 935), "opens at 1658 by 935 in the middle: \(wide)")
        expect(DashboardController.usualPlace(on: small) == small.insetBy(dx: 40, dy: 40), "a smaller screen keeps a margin around it")
        // Names: every earlier one and every tab's opens the right tab.
        let names: [(String, DashTab)] = [("overview", .today), ("today", .today), ("builds", .releases), ("releases", .releases), ("launch", .today), ("health", .releases), ("alerts", .production),
                                          ("app", .production), ("production", .production), ("agents", .agents), ("usage", .usage), ("prs", .pullRequests), ("linear", .issues), ("issues", .issues)]
        for (name, tab) in names { expect(DashPane(rawValue: name)?.tab == tab, "--show-dashboard \(name) opens \(tab.title)") }
        expect(DashPane(rawValue: "nothing") == nil, "an unknown name opens nothing special")
        expect(DashPane.allCases.allSatisfy { DashPane(rawValue: $0.rawValue) == $0 && $0.tab.panes.contains($0) }, "every page has a name and a tab")
        DashHeaderCheck.run(expect)
        let state = DashboardState()
        state.pane = .health; state.tab = .usage; state.tab = .releases
        expect(state.pane == .health, "a tab comes back on the page it was left on")
        state.reset()
        expect(state.pane == .today, "the window opens on Today")
        state.tab = .releases
        expect(state.pane == .builds, "after opening again a tab starts on its first page")
        failures += clicks()
        print(failures == 0 ? "dashboard window check: ok" : "dashboard window check: \(failures) failed")
        return failures == 0 ? 0 : 1
    }

    /// A real click on a page in the bar, sent through the window: the title bar must not take it. The window
    /// stays far off the screen. It must also take the small size without growing by the title bar's height.
    @MainActor private static func clicks() -> Int {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let store = ReleaseBoardStore(fixture: true)
        let state = DashboardState()
        state.pane = .linear
        let model = ReleaseBoardModel(board: store, sessions: nil, builds: nil, reviews: nil, prod: nil, fixture: true)
        let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 1320, height: 860), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        DashboardController.configure(window)
        window.contentViewController = DashboardController.host(DashboardRoot(model: model, board: store, state: state))
        window.setFrame(NSRect(x: -30000, y: -30000, width: 1320, height: 860), display: true)
        func settle() { for _ in 0..<6 { window.contentView?.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) } }
        window.orderBack(nil)      // a window that was never ordered in does not pass clicks on
        settle()
        // Today's place in the bar, which stands where a title bar would.
        let row = NSPoint(x: DashShellSize.middle(.today, window.frame.width), y: window.frame.height - DashShellSize.bar / 2)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let e = NSEvent.mouseEvent(with: type, location: row, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { window.sendEvent(e) }
        }
        settle()
        var failed = 0
        if state.pane != .today { print("FAIL: a click on Today in the bar opens the page (the title bar took it)"); failed += 1 }
        window.setFrame(NSRect(x: -30000, y: -30000, width: 980, height: 620), display: true)
        settle()
        if window.frame.size != NSSize(width: 980, height: 620) { print("FAIL: the window takes its small size, got \(window.frame.size)"); failed += 1 }
        window.orderOut(nil)
        return failed
    }
}
