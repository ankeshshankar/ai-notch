import AppKit
import Combine

/// The menu bar while the dashboard is in front. Everything in the top bar is also a command here:
/// the tabs (1-9 and 0), the time range, refresh, search, the pin and Setup. An accessory app has no menu of its own,
/// so this adds the minimum a window needs: the app menu, Edit (the search field), Dashboard.
@MainActor
enum DashboardMenu {
    private static let handler = Handler()

    static func install(controller: DashboardController) {
        guard NSApp.mainMenu?.items.contains(where: { $0.title == "Dashboard" }) != true else { return }
        handler.controller = controller
        let main = NSApp.mainMenu ?? NSMenu()
        if main.items.isEmpty {
            let app = NSMenuItem(); main.addItem(app)
            let menu = NSMenu()
            menu.addItem(withTitle: "Quit AI Notch", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            app.submenu = menu
            let setup = NSMenuItem(title: "Setup\u{2026}", action: #selector(Handler.setup), keyEquivalent: ",")
            setup.target = handler
            menu.insertItem(setup, at: 0)
            menu.insertItem(.separator(), at: 1)
            let edit = NSMenuItem(title: "Edit", action: nil, keyEquivalent: ""); main.addItem(edit)
            let editMenu = NSMenu(title: "Edit")
            editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
            editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
            editMenu.addItem(.separator())
            editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
            editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
            editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
            editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
            edit.submenu = editMenu
        }
        let item = NSMenuItem(title: "Dashboard", action: nil, keyEquivalent: "")
        let menu = NSMenu(title: "Dashboard")
        menu.autoenablesItems = true
        for tab in DashTab.allCases {
            let entry = NSMenuItem(title: tab.title, action: #selector(Handler.pickTab(_:)), keyEquivalent: tab.key)
            entry.target = handler
            entry.representedObject = tab.rawValue
            menu.addItem(entry)
            // A tab with more than one page lists them under it.
            if tab.panes.count > 1 {
                for pane in tab.panes {
                    let page = NSMenuItem(title: pane.title, action: #selector(Handler.pick(_:)), keyEquivalent: "")
                    page.indentationLevel = 1
                    page.target = handler
                    page.representedObject = pane.rawValue
                    menu.addItem(page)
                }
            }
        }
        menu.addItem(.separator())
        let range = NSMenuItem(title: "Time Range", action: nil, keyEquivalent: "")
        let rangeMenu = NSMenu(title: "Time Range")
        for option in DashRange.allCases {
            let entry = NSMenuItem(title: option.rawValue, action: #selector(Handler.range(_:)), keyEquivalent: "")
            entry.target = handler
            entry.representedObject = option.rawValue
            rangeMenu.addItem(entry)
        }
        range.submenu = rangeMenu
        menu.addItem(range)
        let openIn = NSMenuItem(title: "Open in", action: nil, keyEquivalent: "")
        let openMenu = NSMenu(title: "Open in")
        openMenu.delegate = handler
        openIn.submenu = openMenu
        menu.addItem(openIn)
        let refresh = NSMenuItem(title: "Refresh", action: #selector(Handler.refresh), keyEquivalent: "r")
        refresh.target = handler
        menu.addItem(refresh)
        let search = NSMenuItem(title: "Search", action: #selector(Handler.search), keyEquivalent: "f")
        search.target = handler
        menu.addItem(search)
        menu.addItem(.separator())
        for (title, key, mods, action) in [
            ("Switch Pull Request\u{2026}", "k", NSEvent.ModifierFlags.command, #selector(Handler.switchPR)),
            ("Review a Branch\u{2026}", "b", [NSEvent.ModifierFlags.command, .shift], #selector(Handler.reviewBranch)),
        ] {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
            entry.keyEquivalentModifierMask = mods
            entry.target = handler
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        let pin = NSMenuItem(title: "Keep in Front", action: #selector(Handler.pin), keyEquivalent: "")
        pin.target = handler
        menu.addItem(pin)
        let close = NSMenuItem(title: "Close Dashboard", action: #selector(Handler.close), keyEquivalent: "w")
        close.target = handler
        menu.addItem(close)
        item.submenu = menu
        main.addItem(item)
        let help = NSMenuItem(title: "Help", action: nil, keyEquivalent: "")
        let helpMenu = NSMenu(title: "Help")
        let shortcuts = NSMenuItem(title: "Review Shortcuts", action: #selector(Handler.reviewShortcuts), keyEquivalent: "/")
        shortcuts.target = handler
        helpMenu.addItem(shortcuts)
        help.submenu = helpMenu
        main.addItem(help)
        NSApp.helpMenu = helpMenu
        NSApp.mainMenu = main
    }

    @MainActor
    private final class Handler: NSObject, NSMenuItemValidation, NSMenuDelegate {
        weak var controller: DashboardController?
        private var paneSink: AnyCancellable?

        @objc func pick(_ sender: NSMenuItem) {
            guard let raw = sender.representedObject as? String, let pane = DashPane(rawValue: raw) else { return }
            controller?.state.pane = pane
        }
        @objc func pickTab(_ sender: NSMenuItem) {
            guard let raw = sender.representedObject as? String, let tab = DashTab(rawValue: raw) else { return }
            controller?.state.tab = tab
        }
        @objc func range(_ sender: NSMenuItem) {
            guard let raw = sender.representedObject as? String, let option = DashRange(rawValue: raw) else { return }
            controller?.state.range = option
        }
        @objc func openLink(_ sender: NSMenuItem) {
            if let item = DashboardLinks.items.first(where: { $0.title == sender.title }) { DashboardLinks.open(item) }
        }
        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            for item in DashboardLinks.items {
                let entry = NSMenuItem(title: item.title, action: #selector(openLink(_:)), keyEquivalent: "")
                entry.target = self
                menu.addItem(entry)
            }
        }
        @objc func refresh() { controller?.state.refresh() }
        @objc func search() { controller?.state.focusSearch() }
        @objc func close() { controller?.hide() }
        @objc func pin() { controller?.togglePin() }
        @objc func setup() { controller?.openSetup() }
        @objc func reviewShortcuts() { onPullRequests { showReviewShortcuts() } }
        @objc func switchPR() { onPullRequests { showCompactPicker() } }
        @objc func reviewBranch() { onPullRequests { startBranchReview() } }

        /// Each review command first moves the dashboard to Pull requests, then runs once the pane has its model.
        private func onPullRequests(_ action: @escaping @MainActor () -> Void) {
            controller?.state.pane = .pullRequests
            let shared = PRReviewWindowController.shared
            if shared.model == nil, let reviews = shared.reviews { _ = shared.ensureModel(reviews) }
            DispatchQueue.main.async { MainActor.assumeIsolated { action() } }
        }

        func validateMenuItem(_ item: NSMenuItem) -> Bool {
            if item.action == #selector(setup) { return true }
            guard let controller, controller.isOpen else { return false }
            if item.action == #selector(pin) { item.state = controller.state.isPinned ? .on : .off }
            if let raw = item.representedObject as? String {
                if item.action == #selector(pickTab(_:)) { item.state = controller.state.tab.rawValue == raw ? .on : .off }
                if item.action == #selector(pick(_:)) { item.state = controller.state.pane.rawValue == raw ? .on : .off }
                if item.action == #selector(range(_:)) { item.isHidden = !controller.state.pane.usesRange; item.state = controller.state.range.rawValue == raw ? .on : .off }
            }
            return true
        }
    }
}
