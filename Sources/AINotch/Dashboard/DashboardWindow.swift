import AppKit
import SwiftUI

/// The dashboard: a normal window with its pages in a sidebar, opened by the four-finger tap and the
/// board shortcut (Control-Option-B), always on Today. It follows the system's light or dark look. Closing it (the button, Esc is
/// the search field's) hands focus back to the app that was in front.
@MainActor
final class DashboardController: NSObject, NSWindowDelegate {
    static let shared = DashboardController()

    private var model: ReleaseBoardModel?
    private var window: NSWindow?
    private var previous: NSRunningApplication?
    let state = DashboardState()
    var isOpen: Bool { window?.isVisible ?? false }

    func configure(model: ReleaseBoardModel) {
        self.model = model
        model.close = { [weak self] in self?.hide() }
        state.onRefresh = { [weak model] in model?.launch.refreshAll() }
        // While the window is closed the page is only being set up; `show` counts the one it opens on.
        state.onPane = { [weak self] in if self?.isOpen == true { OpenCounter.page($0) } }
        DashboardMenu.install(controller: self)
        installPaneKeys()
    }

    private var paneKeys: Any?

    /// Command-1 to Command-7 switch tabs from every page. The Pull requests pane has focusable
    /// views of its own that can take a key before the menu sees it, so the dashboard window
    /// checks these keys first; the menu items stay for the menu and the shortcut list.
    private func installPaneKeys() {
        guard paneKeys == nil else { return }
        paneKeys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isOpen, event.window === self.window,
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                  let key = event.charactersIgnoringModifiers, key.count == 1, let n = Int(key), n >= 1,
                  n <= DashTab.allCases.count else { return event }
            self.state.tab = DashTab.allCases[n - 1]
            return nil
        }
    }

    func toggle() { isOpen ? hide() : show() }

    func show(pane: DashPane? = nil) {
        guard let model else { return }
        if isOpen {
            if let pane { state.pane = pane }
            NSApp.activate()
            window?.makeKeyAndOrderFront(nil)
            return
        }
        previous = NSWorkspace.shared.frontmostApplication
        state.reset()
        if let pane { state.pane = pane }
        let window = self.window ?? makeWindow(model)
        if !window.styleMask.contains(.fullScreen) { center(window) }
        model.open()
        state.visible = true
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        OpenCounter.page(state.pane)
    }

    func hide() {
        guard isOpen, let window else { return }
        if window.styleMask.contains(.fullScreen) {
            hideAfterExit = true
            window.toggleFullScreen(nil)
            return
        }
        state.visible = false
        window.orderOut(nil)
        model?.launch.markSeen()
        model?.closed()
        // Focus goes back to the app that was in front, if it is still running.
        if let app = previous, !app.isTerminated, app != NSRunningApplication.current { app.activate() }
        previous = nil
    }

    /// Covered, minimised or on another Space: the page stops its clock until it can be seen again.
    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let window, isOpen || window.isMiniaturized else { return }
        let seen = window.occlusionState.contains(.visible) && isOpen
        if state.visible != seen { state.visible = seen }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        hide()
        return false
    }

    private func center(_ window: NSWindow) {
        let point = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        let size = NSSize(width: min(1320, screen.visibleFrame.width - 80), height: min(860, screen.visibleFrame.height - 80))
        let frame = NSRect(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.midY - size.height / 2, width: size.width, height: size.height)
        window.setFrame(frame, display: false)
    }

    private func makeWindow(_ model: ReleaseBoardModel) -> NSWindow {
        let host = Self.host(DashboardRoot(model: model, board: model.board, state: state))
        let window = NSWindow(contentViewController: host)
        window.title = "AI Notch"
        window.minSize = NSSize(width: 980, height: 620)
        Self.configure(window)
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("")
        window.delegate = self
        self.window = window
        return window
    }

    /// The page under the title bar: it fills the whole window, and the window's own minimum size is the only one (the
    /// page's would add the title bar's height to it).
    static func host(_ root: DashboardRoot) -> NSHostingController<DashboardRoot> {
        let host = NSHostingController(rootView: root)
        host.sizingOptions = []
        host.safeAreaRegions = []
        return host
    }

    /// The window's behaviour: a real full-screen window (the green button opens its own Space, as Setup's does), which
    /// `show()` still brings forward from another Space. Checked by `--dashboard-window-check`.
    static func configure(_ window: NSWindow) {
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenPrimary]
        // The page draws its own top bar. An empty toolbar gives the title bar that bar's height, so the three window
        // buttons stand in its middle.
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        let bar = NSToolbar(identifier: "dashboard")
        bar.allowsUserCustomization = false
        window.toolbar = bar
        window.toolbarStyle = .unified
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        // Closed while full screen: the window left full screen first, now it goes.
        if hideAfterExit { hideAfterExit = false; hide() }
    }

    private var hideAfterExit = false

    /// Dev previews: the window at an exact size (points), centred on the screen.
    func setPreviewSize(_ size: NSSize) {
        guard let window else { return }
        let screen = window.screen ?? NSScreen.main ?? NSScreen.screens[0]
        let v = screen.visibleFrame
        window.minSize = NSSize(width: 100, height: 100)
        window.setFrame(NSRect(x: v.midX - size.width / 2, y: v.midY - size.height / 2, width: size.width, height: size.height), display: true)
    }

    /// The window's number and frame, for a preview's screenshots.
    var windowInfo: (number: Int, frame: NSRect)? { window.map { ($0.windowNumber, $0.frame) } }
}
