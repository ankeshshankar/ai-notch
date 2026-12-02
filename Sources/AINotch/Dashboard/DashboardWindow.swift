import AppKit
import SwiftUI

/// The dashboard: a normal titled window with a sidebar, opened by the four-finger tap and the
/// board shortcut (Control-Option-B), always on Prod > Overview. Closing it (the button, Esc is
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
        state.onRefresh = { [weak model] in model?.refreshAll() }
        DashboardMenu.install(controller: self)
        installPaneKeys()
    }

    private var paneKeys: Any?

    /// Command-1 to Command-9 switch panes from every pane. The Pull requests pane has focusable
    /// views of its own that can take a key before the menu sees it, so the dashboard window
    /// checks these keys first; the menu items stay for the menu and the shortcut list.
    private func installPaneKeys() {
        guard paneKeys == nil else { return }
        paneKeys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isOpen, event.window === self.window,
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                  let key = event.charactersIgnoringModifiers, key.count == 1, let n = Int(key), n >= 1,
                  n <= DashPane.allCases.count else { return event }
            self.state.pane = DashPane.allCases[n - 1]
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
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func hide() {
        guard isOpen, let window else { return }
        if window.styleMask.contains(.fullScreen) {
            hideAfterExit = true
            window.toggleFullScreen(nil)
            return
        }
        window.orderOut(nil)
        model?.closed()
        // Focus goes back to the app that was in front, if it is still running.
        if let app = previous, !app.isTerminated, app != NSRunningApplication.current { app.activate() }
        previous = nil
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
        let host = NSHostingController(rootView: DashboardRoot(model: model, board: model.board, state: state))
        let window = NSWindow(contentViewController: host)
        window.toolbarStyle = .unified
        window.appearance = NSAppearance(named: .darkAqua)
        window.title = "AI Notch"
        window.minSize = NSSize(width: 980, height: 620)
        Self.configure(window)
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("")
        window.delegate = self
        self.window = window
        return window
    }

    /// The window's behaviour: a real full-screen window (the green button opens its own Space, as Setup's does), which
    /// `show()` still brings forward from another Space. Checked by `--dashboard-window-check`.
    static func configure(_ window: NSWindow) {
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenPrimary]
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
