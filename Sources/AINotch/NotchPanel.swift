import AppKit
import DashCore
import Combine
import NotchCore
import SwiftUI

/// Where the notch is, and how big: on the built-in display when it has one, else a pill
/// at the top centre of the main display.
struct NotchGeometry {
    var screen: NSRect
    var notchWidth: CGFloat
    var notchHeight: CGFloat
    var hasNotch: Bool
    /// The opened notch: one "Needs you" queue, as wide as the mockup (kept 40 pt from each screen edge).
    var queueWidth: CGFloat { min(700, screen.width - 80) }
    /// The tallest the expanded body may grow below the strip, about half the screen at most;
    /// past it the list scrolls. The window is a fixed transparent box, and its size costs
    /// nothing to draw.
    var maxHeight: CGFloat { min(620, (screen.height * 0.55).rounded(), screen.height - notchHeight - 60) }

    static func current() -> NotchGeometry {
        let notched = NSScreen.screens.first { $0.safeAreaInsets.top > 0 }
        if let screen = notched, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            return NotchGeometry(
                screen: screen.frame,
                notchWidth: screen.frame.width - left.width - right.width,
                notchHeight: screen.safeAreaInsets.top,
                hasNotch: true
            )
        }
        let screen = NSScreen.main ?? NSScreen.screens[0]
        return NotchGeometry(screen: screen.frame, notchWidth: 120, notchHeight: NSStatusBar.system.thickness, hasNotch: false)
    }
}

extension NSWindow.Level {
    /// Where the notch sits: above the menu bar and everything else on screen.
    static let notch = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
    /// Every window, alert and file picker AI Notch opens itself uses this, one step over the
    /// notch, so the notch opening on hover never covers something you are typing into.
    static let aboveNotch = NSWindow.Level(rawValue: NSWindow.Level.notch.rawValue + 1)
}

extension NSWindow {
    /// Runs an alert or file picker modally with its window over the notch. AppKit drops a modal
    /// window to its own lower level when the modal session starts, so the level is put back
    /// on each update until the window is answered.
    @MainActor
    func runModalAboveNotch<T>(_ run: () -> T) -> T {
        level = .aboveNotch
        let observer = NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: self, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if self?.level != .aboveNotch { self?.level = .aboveNotch } }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        return run()
    }
}

/// A borderless panel above the menu bar that never takes focus from your editor.
final class NotchPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .notch
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        isMovable = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
    }

    /// Never key except while typing in the reply field: a click on it (the pin, Details, a row) must
    /// leave your keystrokes with the app you were typing in. Buttons still take the first
    /// click (see ClickThroughHostingView).
    override var canBecomeKey: Bool { typing }
    /// True only while the reply field has focus: then the panel takes keys (it still does not
    /// activate the app), and gives them back the moment the field is done.
    var typing = false
    override var canBecomeMain: Bool { false }
}

/// Hover for views in the panel. SwiftUI's onHover never fires there: the panel is never key and
/// the app is rarely active. A view names its frame (`.global`, the window's top-left points) as
/// a zone, or a grid of cells; the controller's pointer tick says where the pointer is, and this
/// publishes which zone (the smallest that holds the pointer) or which cell it is over, only when
/// that changes.
@MainActor
final class HoverHub: ObservableObject {
    struct Cell: Equatable {
        var grid: String
        var column: Int
        var row: Int
    }

    var zones: [String: CGRect] = [:]
    /// A grid's frame and its pitch (a cell and the gap after it).
    var grids: [String: (frame: CGRect, pitch: CGFloat)] = [:]
    @Published private(set) var hovered: String?
    @Published private(set) var cell: Cell?

    func update(_ point: CGPoint?) {
        var over: String?
        var overCell: Cell?
        if let point {
            over = zones.filter { $0.value.contains(point) }.min { $0.value.width * $0.value.height < $1.value.width * $1.value.height }?.key
            for (name, grid) in grids where grid.frame.contains(point) && grid.pitch > 0 {
                overCell = Cell(grid: name, column: Int((point.x - grid.frame.minX) / grid.pitch), row: Int((point.y - grid.frame.minY) / grid.pitch))
            }
        }
        if over != hovered { hovered = over }
        if overCell != cell { cell = overCell }
    }
}

private struct HoverHubKey: EnvironmentKey {
    static let defaultValue: HoverHub? = nil
}

extension EnvironmentValues {
    /// The notch's hover tracking; nil outside the notch (onHover works there).
    var hoverHub: HoverHub? {
        get { self[HoverHubKey.self] }
        set { self[HoverHubKey.self] = newValue }
    }
}

/// Gives `content` whether the pointer is over it, through the hub, and keeps its zone current.
struct HoverZone<Content: View>: View {
    @ObservedObject var hub: HoverHub
    let key: String
    @ViewBuilder var content: (Bool) -> Content

    var body: some View {
        content(hub.hovered == key)
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { hub.zones[key] = $0 }
            .onDisappear { hub.zones[key] = nil }
    }
}

/// A hosting view that takes the first click, so a row answers without a focusing click first.
final class ClickThroughHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Owns the panel. The window never moves or resizes: it is a fixed, transparent box under the
/// notch that lets every click through except over the black shape, and SwiftUI alone animates
/// the shape between hugging the notch and the dropped-down session list.
@MainActor
final class NotchController: ObservableObject {
    @Published private(set) var isExpanded = false {
        didSet {
            guard isExpanded != oldValue else { return }
            // Whoever opens it says first whether the pointer is over it (`isLooking`).
            if isExpanded {
                if let closedAt, openPanel != nil, !PanelMemory.keeps(closedFor: Date().timeIntervalSince(closedAt), needs: stage?.count ?? 0) { openPanel = nil }
                store.panelOpened()
                builds.panelOpened(looking: isLooking)
                reviews.panelOpened()
            } else {
                isLooking = false
                isByKey = false
                revealHold = nil
                menuHold = nil
                closedAt = Date()
                pager.reset()
                StopWatcher.shared.show(nil)
                builds.panelClosed()
            }
            machine.setPanelOpen(isExpanded && openPanel == Self.machinePanel)
            vpn.setPanelOpen(isExpanded && openPanel == Self.vpnPanel)
            CommandsStore.shared.setPanelOpen(isExpanded && openPanel == Self.commandsPanel)
            if !isExpanded { stayUntil = nil; pager.arm = NotchPages.armDelay }
            stage?.follow()
            retime()
        }
    }
    /// The notch itself; made last, it asks this for what it shows.
    private(set) var stage: StudioStage?
    /// After an answer the notch stays a moment, so its character can be seen to take it.
    private var stayUntil: Date?
    /// The pointer has to stay this long before the studio opens: passing over it on the way to a menu opens nothing.
    private var openWork: DispatchWorkItem?
    /// When the notch last closed; nil when a panel was asked for by name since.
    private var closedAt: Date?
    /// Which full-width panel is open under the header: Usage, Code, Board, Machine, VPN or PRs, one at a time.
    @Published var openPanel: String? {
        didSet {
            machine.setPanelOpen(isExpanded && openPanel == Self.machinePanel)
            vpn.setPanelOpen(isExpanded && openPanel == Self.vpnPanel)
            CommandsStore.shared.setPanelOpen(isExpanded && openPanel == Self.commandsPanel)
            if let openPanel, openPanel != oldValue { OpenCounter.panel(openPanel) }
            if openPanel != oldValue { stage?.follow() }
        }
    }
    /// The full list of agents, with their details, replies and helpers.
    nonisolated static let agentsPanel = "Agents"
    nonisolated static let machinePanel = "Machine"
    nonisolated static let commandsPanel = "Background tasks"
    nonisolated static let vpnPanel = "VPN"
    nonisolated static let pullRequestsPanel = "Pull requests"
    nonisolated static let boardPanel = "Board"
    nonisolated static let prodPanel = "Production"
    /// The pull request a session's link (or a chip) asked the PRs section to show; read once there.
    @Published var focusedPullRequest: String?
    @Published private(set) var geometry = NotchGeometry.current()
    /// Pinned open: the notch stays expanded until unpinned, and no click or pointer leaving
    /// collapses it. Remembered across restarts.
    @Published private(set) var isPinned = UserDefaults.standard.bool(forKey: NotchController.pinnedKey)
    /// The shape as the studio laid it out, in the window's top-left points; zero until its first layout. Closed, a name
    /// beside the notch is part of it, so it is not centred in the window.
    var shapeRect: CGRect = .zero
    /// Which of the things that need the user is on the opened notch.
    let pager = NotchPager()
    /// Hover for the views in the panel (see HoverHub): SwiftUI's onHover never fires there.
    let hover = HoverHub()

    private static let pinnedKey = "notch.pinned"
    private let store: SessionStore
    private let builds: BuildStore
    private let prod: ProdStore
    private let machine: MachineStore
    private let vpn: VPNStore
    let reviews: ReviewStore
    /// A notification's Open showed the Machine panel: it stays open, as if pinned, until the
    /// pointer has been over it and left, or 20 seconds pass untouched.
    private var revealHold: Date?
    /// A menu of the opened notch is showing. It hangs below the notch, so the pointer leaves the
    /// shape to use it: the notch stays open, and until `menuHold`, for what was picked.
    private var menuIsOpen = false {
        didSet {
            guard menuIsOpen != oldValue else { return }
            menuHold = menuIsOpen ? nil : Date().addingTimeInterval(3)
            trackPointer()
        }
    }
    /// Unlike `revealHold` the pointer does not end it: a panel growing past the pointer is not a look.
    private var menuHold: Date?
    /// `--preview`: always expanded, in the middle of the screen, for a look without hovering;
    /// `--preview --collapsed`: the collapsed strip there instead; `--preview --hover`: there,
    /// but opening on hover and closing (or staying pinned) as the real notch does.
    private let isPreview = CommandLine.arguments.contains("--preview")
    private let isCollapsedPreview = CommandLine.arguments.contains("--preview") && CommandLine.arguments.contains("--collapsed")
    private let isHoverPreview = CommandLine.arguments.contains("--preview") && CommandLine.arguments.contains("--hover")
    /// Always expanded and never tracking the pointer: the still preview.
    private var isStill: Bool { isPreview && !isHoverPreview }
    /// A bench opens and closes by itself: the real pointer neither helps nor gets in the way, and clicks go past it.
    private let isBench = CommandLine.arguments.contains(StudioBench.flag)
    private var mouse: NSPoint { isBench ? NSPoint(x: -10_000, y: -10_000) : NSEvent.mouseLocation }
    /// Expanded with the pointer over it. Pinned with the pointer away, the notch stays open but
    /// nothing on show counts as looked at (a failed run stays unseen), as when it is closed.
    private var isLooking = false {
        didSet {
            guard isLooking != oldValue else { return }
            if isLooking { isByKey = false }
            prod.setLooking(isLooking)
            reviews.setLooking(isLooking)
        }
    }
    /// A full-screen window fills the notch's screen: pinned gives way to hover until it leaves.
    private var fullScreenAhead = false
    private let panel = NotchPanel()
    private var collapseWork: DispatchWorkItem?
    private var monitors: [Any] = []
    private var timer: Timer?
    private var tickIsFast = false
    /// The pointer is close to the closed notch (see `trackPointer`), so a fast tick may be needed.
    private var pointerIsNear = false
    private static let debugPointer = CommandLine.arguments.contains("--debug")
    private var watchers: Set<AnyCancellable> = []

    init(store: SessionStore, builds: BuildStore, prod: ProdStore, machine: MachineStore, vpn: VPNStore, reviews: ReviewStore) {
        self.store = store
        self.builds = builds
        self.prod = prod
        self.machine = machine
        self.vpn = vpn
        self.reviews = reviews
        NotchReviewRuns.shared.attach(reviews)
        let made = StudioStage(controller: self, stores: .init(sessions: store, builds: builds, prod: prod, machine: machine, vpn: vpn, reviews: reviews))
        stage = made
        panel.contentView = made
        // Production's news beside the closed notch gives way to a full-screen app (notification only).
        prod.popBlocker = { [weak self] in self?.fullScreenWindowAhead() == true ? "full screen" : nil }
        machine.reveal = { [weak self] in self?.reveal(panel: Self.machinePanel) }
        vpn.reveal = { [weak self] in self?.reveal(panel: Self.vpnPanel) }
        Reminders.shared.onTell = { [weak self] list in self?.tell(list) }
        StopWatcher.shared.onTell = { [weak self] stops in self?.tell(stops) }
        if isStill && !isCollapsedPreview {
            isExpanded = true
            isLooking = true
            store.panelOpened()
            builds.panelOpened()
            prod.setLooking(true)
            reviews.panelOpened()
            reviews.setLooking(true)
            // `--preview --board`: the Board open, for a look.
            if CommandLine.arguments.contains("--board") { openPanel = Self.boardPanel }
            // `--preview --panel <Usage|Code|Board|PRs|Commands|Machine|VPN>`: any panel open, for a look.
            if let at = CommandLine.arguments.firstIndex(of: "--panel"), at + 1 < CommandLine.arguments.count {
                openPanel = CommandLine.arguments[at + 1]
            }
            // The older made-up queues are the Agents page.
            if openPanel == nil, NotchFixture.queue != nil { openPanel = Self.agentsPanel }
        }
        placeWindow()
        stage?.follow()
        panel.orderFrontRegardless()

        // Mouse moves outside our window reach the global monitor, those over it the local one.
        let track: (NSEvent) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.trackPointer() } }
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: track) as Any)
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { event in
            track(event)
            return event
        } as Any)
        // And a tick for a shape that changed under a pointer standing still: 12 times a second
        // while the notch is open or the pointer is near it, twice a second otherwise.
        startTick(fast: true)

        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in
                guard let self else { return }
                geometry = NotchGeometry.current()
                stage?.setNotch(geometry)
                placeWindow()
            }
            .store(in: &watchers)

        NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)
            .sink { [weak self] _ in if self?.isExpanded == true { self?.menuIsOpen = true } }
            .store(in: &watchers)
        NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)
            .sink { [weak self] _ in self?.menuIsOpen = false }
            .store(in: &watchers)

        // Entering or leaving a full-screen space, or another app coming forward there.
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            workspace.publisher(for: name)
                .sink { [weak self] _ in self?.checkFullScreenSoon() }
                .store(in: &watchers)
        }
        checkFullScreen()
    }

    /// Pinned and nothing full-screen in the way: the notch stays expanded. Also for a while after
    /// a notification's Open showed a panel.
    private var holdsOpen: Bool {
        if panel.typing || menuIsOpen { return true }
        if let menuHold, menuHold > Date() { return !isStill }
        if let revealHold, revealHold > Date() { return !isStill }
        return isPinned && !fullScreenAhead && !isStill
    }

    /// Opens the notch on `panel` (a notification's Open), held open until the pointer has been
    /// over it and left, or 20 seconds.
    func reveal(panel: String) {
        openPanel = panel
        closedAt = nil
        guard !isStill else { return }
        revealHold = Date().addingTimeInterval(20)
        if !isExpanded {
            isLooking = false
            isExpanded = true
        }
    }

    /// Opens the notch once for agents that stand still, a question first. Never over a full-screen app, and never in place
    /// of what is on screen already.
    private func tell(_ stops: [AgentStop]) {
        guard let first = stops.first, !isExpanded, !isStill, !fullScreenWindowAhead() else { return }
        openPanel = nil
        if first.kind == .waits { StopWatcher.shared.show(first) } else { pager.turn(to: NotchNeed.stuckId) }
        open()
    }

    /// Opens the notch once for a reminder, on its page; after that it waits on the closed notch.
    private func tell(_ list: [Reminder]) {
        guard let first = list.first, !isExpanded, !isStill, !fullScreenWindowAhead() else { return }
        openPanel = nil
        pager.turn(to: NotchNeed.reminder(DueReminder(reminder: first, line: "")).id)
        open()
    }

    /// On its own page, held open like a notification's Open.
    func open() {
        openPanel = nil
        closedAt = nil
        guard !isStill else { return }
        revealHold = Date().addingTimeInterval(20)
        guard !isExpanded else { return }
        isLooking = false
        isExpanded = true
    }

    /// A button that puts it off: closed now, whatever held it open for the alert.
    func dismiss() {
        revealHold = nil
        menuHold = nil
        collapse()
    }

    /// ⌃⌥Space: opens the notch (held open like a notification's Open), or closes it, pinned or not.
    func toggleFromKeyboard() {
        if isExpanded {
            revealHold = nil
            menuHold = nil
            collapseWork?.cancel()
            collapseWork = nil
            if !isStill { isExpanded = false }
        } else {
            guard !isStill else { return }
            revealHold = Date().addingTimeInterval(20)
            isLooking = false
            isByKey = true
            // Whoever asks by key knows what comes: it can be answered a little sooner.
            pager.arm = 0.25
            isExpanded = true
        }
    }

    /// Opened with ⌃⌥Space, and the pointer has not come in: the arrows and Esc are the notch's (Hotkeys.hold).
    private var isByKey = false
    func turnByKey(_ by: Int) {
        guard isExpanded, openPanel == nil else { return }
        if revealHold != nil { revealHold = Date().addingTimeInterval(20) }
        stage?.turn(by)
    }
    /// Esc: the menu, then a page, then the notch itself.
    func escape() { if isExpanded, stage?.back() != true { toggleFromKeyboard() } }

    /// An answer to a prompt, by click or by key. The store decides whether it counts.
    func answer(_ id: String, _ decision: ApprovalDecision) {
        store.approvals.answer(id, decision)
        guard let stage, !store.approvals.pending.contains(where: { $0.id == id }) else { return }
        stay()
        stage.answered("ask:\(id)", decision == .deny ? .sad : .glad)
    }
    func stay() {
        let until = Date().addingTimeInterval(2.6)
        stayUntil = until
        // Opened by key for this answer: with nothing left to answer it need not wait for anyone.
        if let hold = revealHold, hold > until, store.approvals.pending.isEmpty { revealHold = until }
    }

    /// The reply field takes focus: the panel may become key until `endTyping`.
    func beginTyping() {
        panel.typing = true
        panel.makeKey()
    }

    func endTyping() {
        guard panel.typing else { return }
        panel.typing = false
        panel.resignKey()
    }

    /// Collapses at once, after a click sent you somewhere else; pinned, it stays open.
    func collapse() {
        endTyping()
        guard !isStill, !holdsOpen else { return }
        collapseWork?.cancel()
        collapseWork = nil
        isExpanded = false
    }

    /// The pin in the header: pinned, the notch stays open; unpinned, it closes once the pointer
    /// leaves, as before.
    func togglePin() {
        isPinned.toggle()
        UserDefaults.standard.set(isPinned, forKey: Self.pinnedKey)
        if isPinned { checkFullScreen() }
    }

    /// The space change lands before the full-screen window settles: look now and once more.
    private func checkFullScreenSoon() {
        guard isPinned else { return }
        checkFullScreen()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.checkFullScreen() }
    }

    /// Whether another app's full-screen window is on the notch's screen now: a window as wide as
    /// the screen that reaches its bottom edge and starts at its top or just under the notch
    /// (where macOS puts a full-screen window on a notched display: 0,39 1800×1130 on a
    /// 1800×1169 one). A zoomed window stops above the Dock and under the menu bar. Read only
    /// while pinned: unpinned, the notch opens only on hover anyway.
    private func checkFullScreen() {
        guard isPinned, !isStill else {
            fullScreenAhead = false
            return
        }
        fullScreenAhead = fullScreenWindowAhead()
    }

    /// The same look, pinned or not (Production's news asks it too).
    func fullScreenWindowAhead() -> Bool {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return Self.fullScreenAhead(windows: windows, screen: geometry.screen, primary: NSScreen.screens.first?.frame ?? geometry.screen,
                                    underNotch: geometry.hasNotch ? geometry.notchHeight : 0, me: getpid())
    }

    /// The test on a window list (CGWindowListCopyWindowInfo's dictionaries), pure for the self-check.
    nonisolated static func fullScreenAhead(windows: [[String: Any]], screen: NSRect, primary: NSRect, underNotch: CGFloat, me: pid_t) -> Bool {
        // Window bounds are top-left based, from the primary display's top.
        let top = primary.maxY - screen.maxY
        let bottom = top + screen.height
        return windows.contains { info in
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  (info[kCGWindowOwnerPID as String] as? Int).map({ pid_t($0) != me }) ?? false,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds) else { return false }
            let spansWidth = abs(rect.minX - screen.minX) < 1 && abs(rect.width - screen.width) < 1
            let reachesBottom = abs(rect.maxY - bottom) < 1
            let startsAtTop = abs(rect.minY - top) < 1 || (underNotch > 0 && rect.minY >= top + underNotch - 1 && rect.minY <= top + underNotch + 2)
            return spansWidth && reachesBottom && startsAtTop
        }
    }

    /// Where the pointer is in the window's top-left points, while the notch is open.
    private func trackHover() {
        guard isExpanded else {
            hover.update(nil)
            stage?.track(nil)
            return
        }
        let point = mouse
        let frame = panel.frame, at = CGPoint(x: point.x - frame.minX, y: frame.maxY - point.y)
        hover.update(at)
        stage?.track(at)
    }

    private func placeWindow() {
        let g = geometry
        // Room around the largest shape for its shadow and for the spring going a little past.
        let width = max(g.queueWidth, StudioView.canvas.width) + 96
        let height = g.notchHeight + g.maxHeight + 48
        let top = isPreview ? g.screen.midY + 300 : g.screen.maxY
        panel.setFrame(NSRect(x: g.screen.midX - width / 2, y: top - height, width: width, height: height), display: true)
    }

    /// The shape on screen, in AppKit's bottom-left coordinates: it hangs from the window's top edge.
    private var shapeOnScreen: NSRect {
        let window = panel.frame, g = geometry
        let rect = shapeRect == .zero ? CGRect(x: (window.width - g.notchWidth) / 2, y: 0, width: g.notchWidth, height: g.notchHeight) : shapeRect
        return NSRect(x: window.minX + rect.minX, y: window.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    private func startTick(fast: Bool) {
        timer?.invalidate()
        tickIsFast = fast
        let tick = Timer(timeInterval: fast ? 0.08 : 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.trackPointer() }
        }
        if !fast { tick.tolerance = 0.1 }
        RunLoop.main.add(tick, forMode: .common)
        timer = tick
    }

    /// The fast tick only while something can change under a still pointer: the notch open or
    /// about to close, pinned or held, or the pointer near the notch. Moves of
    /// the pointer arrive from the monitors at once, so a far pointer needs no fast tick.
    private func retime() {
        let fast = isExpanded || isPinned || revealHold != nil || collapseWork != nil || pointerIsNear || isStill
        if fast != tickIsFast, timer != nil { startTick(fast: fast) }
        let hasKeys = isByKey && isExpanded && !panel.typing
        Hotkeys.shared.hold(arrows: hasKeys && openPanel == nil && pager.pages.ids.count > 1, escape: hasKeys)
    }

    private func trackPointer() {
        defer { retime() }
        trackHover()
        guard !isStill else {
            if panel.ignoresMouseEvents { panel.ignoresMouseEvents = false }
            return
        }
        let point = mouse, shape = shapeOnScreen
        var nearZone = shape.insetBy(dx: -80, dy: -80)
        nearZone.size.height += 80
        pointerIsNear = nearZone.contains(point)
        // A little slop, and up to the very top edge, so the screen's edge counts as the notch.
        var zone = shape.insetBy(dx: -6, dy: -6)
        zone.size.height += 6
        let isInside = zone.contains(point)
        if Self.debugPointer {
            FileHandle.standardError.write("pointer \(point) shape \(shapeRect) zone \(zone) window \(panel.frame) inside \(isInside) expanded \(isExpanded) pinned \(isPinned) looking \(isLooking) fullScreen \(fullScreenAhead) key \(panel.isKeyWindow)\n".data(using: .utf8)!)
        }
        // Each change is a call to the window server; the tick runs 12 times a second.
        if panel.ignoresMouseEvents == isInside { panel.ignoresMouseEvents = !isInside }

        if !isInside, let work = openWork { work.cancel(); openWork = nil }
        if isInside {
            collapseWork?.cancel()
            collapseWork = nil
            // Shown by a notification and now looked at: from here it closes as usual.
            if revealHold != nil { revealHold = Date().addingTimeInterval(-1) }
            if !isExpanded {
                guard openWork == nil else { return }
                let work = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.openWork = nil
                        guard !self.isExpanded else { return }
                        self.isLooking = true
                        self.isExpanded = true
                    }
                }
                openWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.09, execute: work)
            } else if !isLooking {
                // Pinned, the pointer is back: as if it had just opened.
                isLooking = true
                store.panelOpened()
                builds.panelOpened()
                reviews.panelOpened()
            }
        } else if holdsOpen {
            collapseWork?.cancel()
            collapseWork = nil
            if !isExpanded {
                // Pinned at launch, or a full-screen window just left: open, nobody looking yet.
                isLooking = false
                isExpanded = true
            } else if isLooking {
                isLooking = false
                builds.lookedAway()
            }
        } else if isExpanded, collapseWork == nil, stayUntil.map({ $0 < Date() }) ?? true {
            // A short grace, so a pointer that slips off the edge does not snap it shut.
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    self?.collapseWork = nil
                    self?.isExpanded = false
                }
            }
            collapseWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.38, execute: work)
        }
    }
}
