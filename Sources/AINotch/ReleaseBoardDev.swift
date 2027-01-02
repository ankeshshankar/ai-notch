import AppKit
import Combine
import SwiftUI

/// `--release-board-preview`: the board on the mockup's sample data, opened at once, for screenshots
/// (dev only). `--theme light|dark` is handled by the caller. Its window number and frame go to
/// stderr as `board-window <number> x y w h`. Actions are dry runs here (see ReleaseBoardStore).
@MainActor
enum ReleaseBoardDev {
    nonisolated(unsafe) static var previewWatch: [Any] = []
    static func preview(_ args: [String]) {
        let isBehind = args.contains("--behind")
        NSApp.setActivationPolicy(isBehind ? .prohibited : .accessory)
        let store = ReleaseBoardStore(fixture: true)
        let model = ReleaseBoardModel(board: store, sessions: args.contains("--sessions") ? { let s = SessionStore(); s.start(); return s }() : nil, builds: nil, reviews: args.contains("--prs-list") ? { let r = ReviewStore(); r.loadFixtures(adding: BoardFixtures.notReady); return r }() : nil, prod: nil, fixture: true)
        ReleaseBoardController.shared.configure(model: model)
        if args.contains("--sessions") { CommandsStore.shared.start() }
        LinearAuthModel.shared.take(.signedIn(scopes: ["read"]), note: nil)
        // `--linear <state>`: the Linear pane in one of its states.
        if let i = args.firstIndex(of: "--linear"), i + 1 < args.count {
            let auth = LinearAuthModel.shared
            switch args[i + 1] {
            case "ended": store.previewLinear(.signInEnded("expired")); auth.take(.signInAgain("expired"), note: nil)
            case "signedout": store.previewLinear(.needsKey, empty: true); auth.take(.signedOut, note: nil)
            case "changed": store.previewLinear(.outdated("tools"))
            case "failed": store.previewLinear(.failed("no answer"))
            case "waiting": auth.take(.waiting, note: nil)
            case "broader": auth.take(.signedIn(scopes: ["read", "write"]), note: nil)
            case "offer": LinearAuthModel.previewOffer = true
            default: break
            }
        }
        let pane = args.firstIndex(of: "--pane").flatMap { $0 + 1 < args.count ? DashPane(rawValue: args[$0 + 1]) : nil }
        if pane == .tasks { TasksPageFixture.seat() }
        ReleaseBoardController.shared.show(pane: pane)
        // Dev: each pane, range and refresh change goes to stderr, so a keyboard test can read it.
        var watch: [Any] = []
        let st = ReleaseBoardController.shared.state
        watch.append(st.$pane.dropFirst().sink { FileHandle.standardError.write(Data("state pane \($0.rawValue)\n".utf8)) })
        watch.append(st.$range.dropFirst().sink { FileHandle.standardError.write(Data("state range \($0.rawValue)\n".utf8)) })
        watch.append(st.$refreshedAt.dropFirst().sink { _ in FileHandle.standardError.write(Data("state refresh\n".utf8)) })
        watch.append(NotificationCenter.default.addObserver(forName: .boardFocusSearch, object: nil, queue: .main) { _ in FileHandle.standardError.write(Data("state search\n".utf8)) })
        previewWatch = watch
        // `--window-size 1512x982`: the real window at that size, for screenshots.
        if !args.contains("--render"), let j = args.firstIndex(of: "--window-size"), j + 1 < args.count {
            let parts = args[j + 1].split(separator: "x").compactMap { Double($0) }
            if parts.count == 2 { ReleaseBoardController.shared.setPreviewSize(NSSize(width: parts[0], height: parts[1])) }
        }
        // `--behind`: under every window and without the focus; `screencapture -l` takes it from there too.
        if isBehind, let info = ReleaseBoardController.shared.windowInfo, let window = NSApp.window(withWindowNumber: info.number) { window.level = .init(rawValue: -1); window.orderBack(nil) }
        if BranchesSample.clicks != nil { listen() }
        if let i = args.firstIndex(of: "--ask"), i + 1 < args.count {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                if args[i + 1] == "rollback", let g = ProductionUpdates.latest(store.updates, channels: store.channelBranches), let r = store.rollback(for: g) { store.ask(.rollback(r)) }
                if args[i + 1] == "rerun" { store.ask(.rerun(.init(workspace: "acme", repo: "api-service", branch: "feat/calendar"))) }
            }
        }
        if let i = args.firstIndex(of: "--query"), i + 1 < args.count { model.query = args[i + 1] }
        // `--render out.png --size 2560x1440`: the dashboard drawn offscreen at any size (a wide window does not fit this screen).
        if let i = args.firstIndex(of: "--render"), i + 1 < args.count {
            let out = args[i + 1]
            var size = NSSize(width: 1512, height: 982)
            if let j = args.firstIndex(of: "--size"), j + 1 < args.count {
                let parts = args[j + 1].split(separator: "x").compactMap { Double($0) }
                if parts.count == 2 { size = NSSize(width: parts[0], height: parts[1]) }
            }
            ReleaseBoardController.shared.hide()
            let state = DashboardState()
            if let pane { state.pane = pane }
            let host = NSHostingView(rootView: DashboardRoot(model: model, board: store, state: state))
            host.frame = NSRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
            window.contentView = host
            window.appearance = NSAppearance(named: .darkAqua)
            window.orderFrontRegardless()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                host.layoutSubtreeIfNeeded()
                guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { exit(3) }
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))
                FileHandle.standardError.write(Data("rendered \(out)\n".utf8))
                exit(0)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            guard let info = ReleaseBoardController.shared.windowInfo else { return }
            FileHandle.standardError.write(Data("board-window \(info.number) \(Int(info.frame.minX)) \(Int(info.frame.minY)) \(Int(info.frame.width)) \(Int(info.frame.height))\n".utf8))
        }
    }

    /// `--branches <count>`: stands behind every window, on every space, and takes its clicks from stdin, so a person at
    /// work on this Mac is not disturbed: `click x y`, `drag x y x2 y2` (points of the screen from its top left).
    private static func listen() {
        guard let info = ReleaseBoardController.shared.windowInfo, let window = NSApp.window(withWindowNumber: info.number) else { return }
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.orderBack(nil)
        func send(_ type: NSEvent.EventType, _ x: Double, _ y: Double, to window: NSWindow) {
            let at = window.convertPoint(fromScreen: NSPoint(x: x, y: (NSScreen.screens.first?.frame.height ?? 0) - y))
            if let e = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(e, atStart: false) }
        }
        func act(_ line: String) {
            let words = line.split(separator: " "), n = words.dropFirst().compactMap { Double($0) }
            guard n.count >= 2 else { return }
            // A popover is a window of its own, over the page.
            let at = NSPoint(x: n[0], y: (NSScreen.screens.first?.frame.height ?? 0) - n[1])
            let target = NSApp.windows.first { $0 !== window && $0.isVisible && $0.frame.contains(at) && $0.contentView != nil } ?? window
            send(.leftMouseDown, n[0], n[1], to: target)
            if words[0] == "drag", n.count == 4 { for i in 1...12 { let t = Double(i) / 12; send(.leftMouseDragged, n[0] + (n[2] - n[0]) * t, n[1] + (n[3] - n[1]) * t, to: target) } }
            send(.leftMouseUp, n.count == 4 ? n[2] : n[0], n.count == 4 ? n[3] : n[1], to: target)
            FileHandle.standardError.write(Data("did \(line)\n".utf8))
        }
        Thread.detachNewThread { while let line = readLine() { DispatchQueue.main.async { MainActor.assumeIsolated { act(line) } } } }
    }
}
