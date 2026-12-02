import AppKit

// `AINotch --dashboard-window-check`: the dashboard window's behaviour flags, on a window that is never shown (nothing
// is put on the screen and no full-screen change is made). The green button needs `.fullScreenPrimary` on a titled,
// resizable window; `.fullScreenAuxiliary` (what it had) only zooms. `show()` still moves the window to the active Space.
enum DashboardWindowCheck {
    static func runIfAsked(_ arguments: [String]) {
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
        print(failures == 0 ? "dashboard window check: ok" : "dashboard window check: \(failures) failed")
        return failures == 0 ? 0 : 1
    }
}
