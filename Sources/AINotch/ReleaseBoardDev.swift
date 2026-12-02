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
        NSApp.setActivationPolicy(.accessory)
        let store = ReleaseBoardStore(fixture: true)
        let model = ReleaseBoardModel(board: store, sessions: nil, builds: nil, reviews: nil, prod: nil, fixture: true)
        ReleaseBoardController.shared.configure(model: model)
        let pane = args.firstIndex(of: "--pane").flatMap { $0 + 1 < args.count ? DashPane(rawValue: args[$0 + 1]) : nil }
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

    /// `--app-tab-render fixture|real out.png [--days N]`: the App tab on sample data or on live reads (PostHog
    /// stays "Add key" because the Keychain is refused here), drawn offscreen and saved as a PNG.
    static func renderAppTab(_ args: [String]) {
        NSApp.setActivationPolicy(.accessory)
        guard let i = args.firstIndex(of: "--app-tab-render"), i + 2 < args.count else { FileHandle.standardError.write(Data("usage: --app-tab-render fixture|real out.png\n".utf8)); exit(2) }
        let fixture = args[i + 1] != "real", out = args[i + 2]
        let board = ReleaseBoardStore(fixture: fixture)
        let model = ReleaseBoardModel(board: board, sessions: nil, builds: nil, reviews: nil, prod: nil, fixture: true, app: AppTabStore(fixture: fixture))
        if let d = args.firstIndex(of: "--days"), d + 1 < args.count, let n = Int(args[d + 1]), !fixture { model.app.days = n }
        model.setTab(.app)
        if !fixture { board.refresh(force: true); model.app.refresh() }
        let size = NSSize(width: 1800, height: 1130)
        let host = NSHostingView(rootView: ReleaseBoardView(model: model, board: board).frame(width: size.width, height: size.height)
            .background(LinearGradient(colors: [Color(red: 0.07, green: 0.06, blue: 0.16), Color(red: 0.10, green: 0.07, blue: 0.12)], startPoint: .topLeading, endPoint: .bottomTrailing)))
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        window.appearance = NSAppearance(named: .darkAqua)
        func save() {
            host.layoutSubtreeIfNeeded()
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { exit(3) }
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))
            FileHandle.standardError.write(Data("rendered \(out)\n".utf8))
            exit(0)
        }
        var waited = 0
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { timer in
            MainActor.assumeIsolated {
                waited += 1
                let ready = fixture ? waited >= 2 : (model.app.data.updatedAt > 0 && !model.app.loading && board.updatedAt > 0)
                if ready || waited > 150 { timer.invalidate(); DispatchQueue.main.asyncAfter(deadline: .now() + 1) { save() } }
            }
        }
    }
}
