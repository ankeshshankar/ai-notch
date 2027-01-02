import AppKit
import SwiftUI

// `AINotch --dashboard-kit-check`: the kit's rules (whole words, source states, contrast), no window.
// `AINotch --dashboard-render kit <out.png> [--light] [--contrast] [--size 1320x860]`: a picture drawn in a window that is
// never put on the screen. Pages add their own names to `DashRender.pages`.

@MainActor
enum DashRender {
    typealias Page = (_ arguments: [String]) -> AnyView
    static var pages: [String: Page] = ["kit": { _ in AnyView(DashKitGallery()) }]

    nonisolated static func runIfAsked(_ arguments: [String]) {
        if arguments.contains("--dashboard-kit-check") { exit(MainActor.assumeIsolated { DashKitCheck.run() }) }
        if arguments.contains("--dashboard-today-check") { exit(MainActor.assumeIsolated { TodayCheck.run() }) }
        if arguments.contains("--street-bench") { exit(MainActor.assumeIsolated { StreetBench.run(arguments) }) }
        guard let i = arguments.firstIndex(of: "--dashboard-render") else { return }
        exit(MainActor.assumeIsolated { run(Array(arguments[(i + 1)...])) })
    }

    static func option(_ name: String, _ arguments: [String]) -> String? {
        arguments.firstIndex(of: name).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
    }

    private static func run(_ arguments: [String]) -> Int32 {
        DashboardPreview.register(); RemindersFixture.register()
        if arguments.contains("--remind") { RemindersFixture.pages() }
        guard arguments.count >= 2, let page = pages[arguments[0]] else {
            FileHandle.standardError.write(Data("usage: --dashboard-render \(pages.keys.sorted().joined(separator: "|")) <out.png> [--light] [--size 1320x860]\n".utf8))
            return 2
        }
        let parts = (option("--size", arguments) ?? "1320x860").split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2 else { return 2 }
        return png(page(arguments), size: CGSize(width: parts[0], height: parts[1]), light: arguments.contains("--light"), contrast: arguments.contains("--contrast"), to: arguments[1]) ? 0 : 1
    }

    /// Draws a view in a window that stays off the screen, and saves it at twice the size.
    static func png(_ view: AnyView, size: CGSize, light: Bool, contrast: Bool = false, to path: String) -> Bool {
        guard let data = draw(view, size: size, light: light, contrast: contrast)?.representation(using: .png, properties: [:]), (try? data.write(to: URL(fileURLWithPath: path))) != nil else { return false }
        print("rendered \(path)")
        return true
    }

    /// The picture itself, at twice the size, once the view has had `turns` turns of the run loop to settle.
    static func draw(_ view: AnyView, size: CGSize, light: Bool, contrast: Bool = false, turns: Int = 18) -> NSBitmapImageRep? {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -30000, y: -30000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        DK.showsContrast = contrast
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(DK.window).environment(\._colorSchemeContrast, contrast ? .increased : .standard))
        host.frame = CGRect(origin: .zero, size: size)
        window.contentView = host
        for _ in 0..<turns { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep
    }
}

/// Every part of the kit on one page.
struct DashKitGallery: View {
    @State private var tab = "Today"
    @State private var range = 0

    private func card(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).dkPanel()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                DKSegments(label: "Pages", items: ["Today", "Agents", "Pull requests"].map { ($0, $0) }, selection: $tab, height: 27)
                Spacer()
                DKSegments(label: "Range", items: [(0, "1 hour"), (1, "4 hours"), (2, "All day")], selection: $range)
            }
            HStack(alignment: .top, spacing: 12) {
                card {
                    HStack(spacing: 8) { DKMark(.waiting); Text("Booking payment fix").font(.dk(.cardName)).foregroundStyle(DK.ink2); Text("waiting 4 min").font(.dk(.cardAge)).foregroundStyle(DK.ink3) }
                    Text("Update the stage data?").font(.dk(.title)).foregroundStyle(DK.ink1).padding(.vertical, 6)
                    DKCommand(["npm run migrate -- --env stage"], of: "npm run migrate -- --env stage")
                    Spacer()
                    HStack(spacing: 8) { Button("Allow once") {}.buttonStyle(.dk(main: true, fill: true)); Button("Allow for this chat") {}.buttonStyle(.dk); Button("Deny") {}.buttonStyle(.dk).disabled(true) }
                }
                card { Text("Tests failed").font(.dk(.title)).foregroundStyle(DK.ink1); Spacer(); Button("Open the log") {}.buttonStyle(.dk(fill: true)) }.frame(width: 260)
                card { Text("Nothing needs you").font(.dk(.titleSmall)).foregroundStyle(DK.ink1); Spacer() }.frame(width: 260)
            }.frame(height: 190)
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    DKHeading("To review", count: 2)
                    ForEach(["Visitor photo upload", "A very long pull request title that does not fit in this row at all"], id: \.self) { title in
                        HStack(spacing: 10) { DKWords(title).font(.dk(.row)).foregroundStyle(DK.ink1); Spacer(minLength: 0); DKRowButton("Review", of: title) {} }.frame(height: 36)
                    }
                    ForEach([false, true], id: \.self) { lit in
                        Button {} label: { HStack { Text(lit ? "The row that is open" : "A row").font(.page(13.5)).foregroundStyle(PageInk.row); Spacer() }.padding(.horizontal, 10).frame(height: 30) }.buttonStyle(PageRowStyle(isLit: lit))
                    }
                }.frame(width: 400).dkPanel()
                VStack(alignment: .leading, spacing: 9) {
                    DKHeading("Sources")
                    DKSourceNote(.reading, what: "pull requests")
                    DKSourceNote(.old(at: 1_797_000_000), what: "pull requests")
                    DKSourceNote(.failed(reason: "HTTP 502", lastGood: 1_797_000_000), what: "issues") {}
                    DKSourceNote(.failed(reason: "HTTP 502", lastGood: nil), what: "issues")
                    DKSourceNote(.off(reason: "No key"), what: "issues")
                    HStack { ForEach([DKTone.waiting, .working, .done, .failed, .idle], id: \.word) { DKMark($0); DKChip($0.word, tone: $0) } }
                    DKMeter(fraction: 0.86, label: "Weekly limit").frame(width: 160)
                    DKMorePill(text: "2 more below, both finished") {}
                }.dkPanel()
                VStack(alignment: .leading, spacing: 12) {
                    DashTag(title: "Fix the date label", line: "Visitor list redesign, 1:12 to 1:17 PM", widest: 280)
                    HStack(spacing: 8) { Button("Open the log") {}.buttonStyle(.page(main: true, 34)); Button("See details") {}.buttonStyle(.page(34)); Button("Open") {}.buttonStyle(.page(28)) }
                    PageLink("Show all", isBig: true) {}
                }
            }
            Spacer()
        }.padding(22)
    }
}

@MainActor
enum DashKitCheck {
    static func run() -> Int32 {
        var failures = 0, checks = 0
        func expect(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }

        // Words in a bar: whole, or none.
        let t = "Running payment tests"
        expect(DKFit.words(t, width: 400, height: 30)?.text == t, "a wide bar has the words on one line")
        let two = DKFit.words(t, width: 90, height: 30)
        expect(two?.text.contains("\n") == true && two?.text.replacingOccurrences(of: "\n", with: " ") == t, "a middle bar has whole words on two lines")
        expect(DKFit.words(t, width: 90, height: 18) == nil, "a low bar takes one line only")
        expect(DKFit.words(t, width: 30, height: 30) == nil, "a narrow bar has no words")
        expect(DKFit.words("", width: 400, height: 30) == nil && DKFit.words(nil, width: 400, height: 30) == nil, "no phrase, no words")
        expect(DKFit.words("Supercalifragilistic", width: 60, height: 30) == nil, "one long word is never split")
        for w in stride(from: 20.0, through: 220, by: 7) {
            for h in [CGFloat(20), 26, 30] {
                guard let got = DKFit.words(t, width: w, height: h) else { continue }
                let lines = got.text.split(separator: "\n")
                expect(lines.allSatisfy { DKFit.width(String($0), got.size, .medium) + 6 <= w }, "words fit in \(w) by \(h)")
                expect(got.text.replacingOccurrences(of: "\n", with: " ") == t && got.size >= 9.5, "all the words, and not too small, in \(w) by \(h)")
                expect(CGFloat(lines.count) * DKFit.pitch(got.size) <= h, "the lines stand inside a bar \(h) high")
            }
        }
        expect(DKFit.words("Running tests", width: 60, height: 26)?.text == "Running\ntests" && DKFit.words("Running tests", width: 60, height: 20) == nil, "the small window's bars take two short lines")
        // Names in a column.
        expect(DKFit.name("Parcel search", width: 200, size: 13.5) == ["Parcel search"], "a short name on one line")
        expect(DKFit.name("By Mira Sen, search-in-the-visitor-list into main", width: 120, size: 11.5, weight: .regular, lines: 1) == ["By Mira Sen\u{2026}"], "no comma before the ellipsis")
        let long = DKFit.name("Reminders for parcels that nobody picked up for three days", width: 150, size: 13.5)
        expect(long.count == 2 && long[1].hasSuffix("\u{2026}"), "a long name takes two lines and says that words were left out")
        expect(long.allSatisfy { DKFit.width($0, 13.5) <= 150 }, "both lines fit")
        expect(DKFit.shorter("one two three") == ["one two three", "one two\u{2026}", "one\u{2026}"], "a row drops whole words")
        for n in [9, 30, 60] {
            let tries = DKFit.shorter((1...n).map { "word\($0)" }.joined(separator: " ")).map { $0.split(separator: " ").count }
            expect(tries.last == 1 && tries == tries.sorted(by: >) && zip(tries.dropFirst(), tries.dropFirst(2)).allSatisfy { $0 - $1 <= 2 }, "a text of \(n) words is tried down to its first word: \(tries)")
        }
        // The row itself: never wider than the place it has, however many words.
        for (n, room) in [(9, 300.0), (60, 700.0), (60, 30.0)] {
            let text = (1...n).map { "background\($0)" }.joined(separator: " ")
            let over = DashShrink.over(DKWords(text), [room], height: 40)
            expect(over.allSatisfy { $0 <= 0.5 }, "\(n) words in \(Int(room)) points run \(Int(over.first ?? 0)) past the edge")
        }
        // Sources: a failure is never silent and never looks like an empty list.
        let clock: (Double) -> String = { _ in "3:12 PM" }
        let names = ["mobile-app": "Mobile app", "backend": "Backend", "acme/mobile-app": "Mobile app", "my-api": "My API", "ios-app": "iOS app", "profile.io": "profile.io", "MyThing": "MyThing", "": ""]
        for (raw, shown) in names { expect(RepoName.shown(raw) == shown, "\(raw) is called \(shown), not \(RepoName.shown(raw))") }
        expect(RepoName.words("Mobile app") == RepoName.words("mobile-app"), "a search finds a repository by either name")
        expect(DKSource.fresh.text("issues") == nil, "a fresh source says nothing")
        expect(DKSource.failed(reason: "x", lastGood: nil).text("issues", clock: clock) == "Could not load issues", "a failure says so")
        expect(DKSource.failed(reason: "x", lastGood: 1).text("issues", clock: clock) == "Could not load issues. Last read at 3:12 PM", "a failure with old data gives its time")
        expect(DKSource.old(at: 1).text("issues", clock: clock) == "Last read at 3:12 PM", "old data gives its time")
        expect(DKSource.off(reason: "").text("issues", clock: clock) == "Issues not set up", "not set up is its own state")
        expect(!DKSource.reading.hasData && !DKSource.failed(reason: "", lastGood: nil).hasData && !DKSource.off(reason: "").hasData && DKSource.failed(reason: "", lastGood: 2).hasData, "only a source that was read has data")
        // Text on its background: 4.5 to 1 or better in every appearance.
        func ratio(_ fg: Color, _ bg: Color, _ name: NSAppearance.Name, over: Color = DK.window) -> Double {
            var out = 0.0
            NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
                func rgba(_ c: Color) -> [Double] { let n = NSColor(c).usingColorSpace(.sRGB)!; return [n.redComponent, n.greenComponent, n.blueComponent, n.alphaComponent].map(Double.init) }
                func mix(_ a: [Double], _ b: [Double]) -> [Double] { (0..<3).map { a[$0] * a[3] + b[$0] * (1 - a[3]) } + [1] }
                func lum(_ c: [Double]) -> Double { let l = c.prefix(3).map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }; return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2] }
                let back = mix(rgba(bg), rgba(over)), a = lum(mix(rgba(fg), back)), b = lum(back)
                out = (max(a, b) + 0.05) / (min(a, b) + 0.05)
            }
            return out
        }
        for (name, high) in [(NSAppearance.Name.aqua, false), (.darkAqua, false), (.aqua, true), (.darkAqua, true)] {
            DK.showsContrast = high
            let pairs: [(String, Color, Color)] = [("title", DK.ink1, DK.card), ("text", DK.ink2, DK.card), ("quiet text", DK.ink3, DK.card), ("quiet text on the window", DK.ink3, DK.window),
                ("amber", DK.amber, DK.card), ("green", DK.green, DK.card), ("red", DK.red, DK.card), ("blue", DK.blue, DK.card),
                ("words on now", .white, DK.now), ("words on earlier", DK.onPast, DK.past), ("words on waiting", DK.onWait, DK.wait), ("words on failed", .white, DK.redBar), ("words on a release", DK.onGreenBar, DK.greenBar)]
            for (what, fg, bg) in pairs { let r = ratio(fg, bg, name); expect(r >= 4.5, "\(what) in \(name.rawValue)\(high ? ", Increase Contrast" : ""): \(String(format: "%.2f", r))") }
            if high { let r = ratio(DK.hair, DK.card, name); expect(r >= 3, "a line in \(name.rawValue), Increase Contrast: \(String(format: "%.2f", r))") }
        }
        DK.showsContrast = false
        print("dashboard-kit-check: \(checks - failures)/\(checks) passed")
        return failures == 0 ? 0 : 1
    }
}
