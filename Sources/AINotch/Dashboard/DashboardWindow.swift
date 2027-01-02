import AppKit
import Combine
import SwiftUI

/// The dashboard: a normal window with its pages along the top, opened by the four-finger tap and the
/// board shortcut (Control-Option-B), always on Today. It follows the system's light or dark look. Closing it (the button, Esc is
/// the search field's) hands focus back to the app that was in front. Pinned (DashPin.swift), it stays over other apps' windows on its own desktop.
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
        state.onPin = { [weak self] in self?.togglePin() }
        state.onSetup = { [weak self] in self?.openSetup() }
        state.isPinned = UserDefaults.standard.bool(forKey: DashPin.key)
        watchScans(model)
        DashboardMenu.install(controller: self)
        installPaneKeys()
    }

    private var paneKeys: Any?

    /// The lists two pages show are scanned often only while that page can be seen. Old review lists are read again when a page with them comes on show,
    /// and the comments the Pull requests page showed are no longer new once it is left.
    private func watchScans(_ model: ReleaseBoardModel) {
        scans = state.$pane.combineLatest(state.$visible).map { Self.looks(at: $0, isSeen: $1) }.removeDuplicates { $0 == $1 }
            .sink { [weak model] looks in
                MainActor.assumeIsolated {
                    CommandsStore.shared.look(looks.tasks)
                    model?.machine?.look(looks.machine)
                    model?.reviews?.setLooking(looks.pulls)
                    if looks.today || looks.pulls { model?.reviews?.readIfOld() }
                }
            }
    }
    private var scans: AnyCancellable?
    /// The pages whose coming on show matters to a store; at most one of them is in sight. Today says how many pull requests wait for a review.
    nonisolated static func looks(at pane: DashPane, isSeen: Bool) -> (tasks: Bool, machine: Bool, pulls: Bool, today: Bool) {
        (isSeen && pane == .tasks, isSeen && pane == .machine, isSeen && pane == .pullRequests, isSeen && pane == .today)
    }

    /// Setup, at the page that fits the one in front.
    func openSetup() { SetupWindowController.shared.show(page: isOpen ? state.pane.setup : nil) }

    /// Command-1 to Command-9 and Command-0 switch tabs and Command-comma opens Setup from every page. The Pull requests pane has focusable
    /// views of its own that can take a key before the menu sees it, so the dashboard window
    /// checks these keys first; the menu items stay for the menu and the shortcut list.
    private func installPaneKeys() {
        guard paneKeys == nil else { return }
        paneKeys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isOpen, event.window === self.window,
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                  let key = event.charactersIgnoringModifiers else { return event }
            if key == "," { self.openSetup(); return nil }
            guard let tab = DashTab(key: key) else { return event }
            self.state.tab = tab
            return nil
        }
    }

    func toggle() { DashPin.closes(isOpen: isOpen, isPinned: state.isPinned, isHere: window?.isOnActiveSpace ?? true) ? hide() : show() }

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
        if !window.styleMask.contains(.fullScreen) { place(window) }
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
        // Focus goes back to the app that was in front, if it is still running. A pinned window can be closed while the
        // user works in another app: that one keeps the focus.
        if NSApp.isActive, let app = previous, !app.isTerminated, app != NSRunningApplication.current { app.activate() }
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

    // MARK: The pin

    func togglePin() {
        state.isPinned.toggle()
        UserDefaults.standard.set(state.isPinned, forKey: DashPin.key)
        if state.isPinned { keepPlace() } else { UserDefaults.standard.removeObject(forKey: DashPin.placeKey) }
        guard let window else { return }
        DashPin.apply(state.isPinned, to: window, isFullScreen: isFullScreen)
    }

    private var isFullScreen: Bool { isGoingFull || window?.styleMask.contains(.fullScreen) == true }
    private var isGoingFull = false
    /// The app puts the window somewhere itself: that is not a place the user gave it.
    private var isPlacing = false

    /// Pinned, where the user left it; else in the middle, at the usual size.
    private func place(_ window: NSWindow) {
        isPlacing = true
        defer { isPlacing = false }
        if state.isPinned, let saved = DashPin.saved() {
            window.setFrame(DashPin.place(saved, screens: NSScreen.screens.map(\.visibleFrame), smallest: window.minSize), display: false)
        } else { center(window) }
        DashPin.apply(state.isPinned, to: window, isFullScreen: false)
    }
    private func keepPlace() {
        guard state.isPinned, !isPlacing, !isFullScreen, let window, window.isVisible, !window.isMiniaturized else { return }
        DashPin.save(window.frame)
    }
    func windowDidMove(_ notification: Notification) { keepPlace() }
    func windowDidResize(_ notification: Notification) { keepPlace() }

    /// Pinned, the window stays while the user goes from app to app: closing it later must not bring back an old one.
    private func followFocus() {
        guard focus == nil else { return }
        focus = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                guard let self, self.state.isPinned, self.isOpen, let app, app != NSRunningApplication.current else { return }
                self.previous = app
            }
        }
    }
    private var focus: (any NSObjectProtocol)?

    func windowWillEnterFullScreen(_ notification: Notification) {
        isGoingFull = true
        if let window { DashPin.apply(state.isPinned, to: window, isFullScreen: true) }
    }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        isGoingFull = false
        DashPin.apply(state.isPinned, to: window, isFullScreen: false)
    }

    private func center(_ window: NSWindow) {
        let point = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        window.setFrame(Self.usualPlace(on: screen.visibleFrame), display: false)
    }
    /// The size the dashboard opens at: the one its owner gave it. A smaller screen keeps a margin around it.
    nonisolated static let usualSize = NSSize(width: 1658, height: 935)
    nonisolated static func usualPlace(on screen: NSRect) -> NSRect {
        let size = NSSize(width: min(usualSize.width, screen.width - 80), height: min(usualSize.height, screen.height - 80))
        return NSRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2, width: size.width, height: size.height)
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
        followFocus()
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
        window.collectionBehavior = DashPin.behaviour(false)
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
        isGoingFull = false
        if let window { DashPin.apply(state.isPinned, to: window, isFullScreen: false) }
        // Pinned while it was full screen: its place is the one it came back to.
        keepPlace()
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
