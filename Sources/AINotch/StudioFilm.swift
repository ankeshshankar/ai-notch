import AppKit
import QuartzCore

// Dev only: the notch for the promo video (`--studio-film <folder>`): a made-up pointer opens it, answers what waits and
// leaves. Every frame is stepped by hand and saved with nothing behind it, so the video can move the desktop on its own.

@MainActor
enum StudioFilm {
    static let flag = "--studio-film"
    static let size = CGSize(width: 960, height: 540), rate = 30.0

    /// The pointer on its way: it starts and lands softly, on a slight curve as a hand does.
    private struct Way { var from: CGPoint, to: CGPoint, start: Double, end: Double }
    private struct Step { var at: Double, run: () -> Void }
    private struct Mark: Encodable { var name: String, at: Double, x: Double, y: Double }

    static func run(_ args: [String]) {
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { FileHandle.standardError.write(Data("usage: \(flag) <folder>\n".utf8)); exit(2) }
        func number(_ name: String) -> Double? { args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? Double(args[$0 + 1]) : nil } }
        NSApp.setActivationPolicy(.accessory)
        let folder = URL(fileURLWithPath: args[i + 1], isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        StudioRenderer.prepare {
            guard StudioRenderer.shared != nil else { print("no Metal: \(StudioRenderer.failure ?? "")"); exit(1) }
            Task { @MainActor in await film(folder, fine: number("--fine") ?? 3, from: number("--from") ?? 0, to: number("--to") ?? .infinity); exit(0) }
        }
    }

    private static func film(_ folder: URL, fine: Double, from: Double, to: Double) async {
        typealias F = StudioFixture
        let camera = CGSize(width: 200, height: 38), left = (size.width - 796) / 2
        let view = StudioView(notch: camera), window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 796, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        view.setNotch(camera, hasCamera: true)
        window.contentView = view
        view.setLight(true)
        view.layoutSubtreeIfNeeded()
        view.draws(at: fine)

        // Whoever is answered goes back to work; the next one comes when the last has heard.
        let approval = F.item("approval")!, question = F.item("question")!, failure = F.item("failure")!, handed = F.item("handed")!
        let choice = "Keep them in the list"
        view.show(F.scene(8))
        view.advance(4)

        var now = 0.0, steps: [Step] = [], ways: [Way] = [], presses: [Double] = [], marks: [Mark] = [], spot = CGPoint(x: 640, y: size.height + 60)
        func on(_ rect: CGRect?) -> CGPoint { rect.map { CGPoint(x: $0.midX + left + 14, y: $0.midY + 5) } ?? spot }
        func go(_ to: CGPoint, _ seconds: Double) { ways.append(Way(from: spot, to: to, start: now, end: now + seconds)); spot = to }
        func press(_ name: String) { presses.append(now); marks.append(Mark(name: name, at: now, x: spot.x, y: spot.y)) }
        func answer(_ item: StudioItem, _ mood: StudioItem.Mood, then next: StudioScene) {
            view.onReady = { view.show(next) }
            view.react(item.id, mood)
        }
        steps = [
            Step(at: 1.0) { view.show(F.scene(8, items: [approval])) },
            Step(at: 2.35) { go(CGPoint(x: 565, y: 22), 0.7) },
            Step(at: 2.95) { view.setOpen(true); marks.append(Mark(name: "open", at: now, x: 480, y: 0)) },
            Step(at: 4.1) { go(on(view.button(approval.id, "allow")), 0.6) },
            Step(at: 4.9) { press("allow"); answer(approval, .glad, then: F.scene(8, items: [question])) },
            Step(at: 6.7) { go(on(view.option(question.id, choice)), 0.55) },
            Step(at: 7.6) { press("answer"); answer(question, .glad, then: F.scene(8, items: [failure])) },
            Step(at: 9.35) { go(on(view.button(failure.id, "send")), 0.55) },
            Step(at: 10.1) { press("hand over"); view.show(F.scene(8, items: [handed])) },
            Step(at: 10.6) { answer(handed, .glad, then: F.scene(8)) },
            Step(at: 11.7) { go(on(view.mark("Dashboard")), 0.6) },
            Step(at: 12.5) { press("dashboard") },
            Step(at: 13.6) { go(CGPoint(x: 700, y: size.height + 60), 0.6) },
            Step(at: 14.6) { view.setOpen(false) },
        ]
        // Numbered by their place in the film, so parts of it can be made at the same time.
        var frame = 0
        while now < 18, now < to {
            while let step = steps.first, step.at <= now + 1e-6 { steps.removeFirst(); step.run() }
            var at = spot
            if let way = ways.last(where: { $0.start <= now }) {
                let t = min(1, (now - way.start) / (way.end - way.start)), e = t < 0.5 ? 8 * t * t * t * t : 1 - pow(-2 * t + 2, 4) / 2
                let far = hypot(way.to.x - way.from.x, way.to.y - way.from.y)
                at = CGPoint(x: way.from.x + (way.to.x - way.from.x) * e + sin(.pi * e) * far * 0.05, y: way.from.y + (way.to.y - way.from.y) * e)
            }
            view.track(view.shape.isEmpty || at.y > 480 ? nil : CGPoint(x: at.x - left, y: at.y), names: false)
            view.advance(1 / rate)
            // The words are SwiftUI's: they are laid out in the run loop's next turn.
            try? await Task.sleep(for: .milliseconds(4))
            if now >= from {
                let since = presses.last.map { now - $0 } ?? 9, down = since < 0.06 ? 0.86 : since < 0.2 ? 0.86 + 0.14 * (since - 0.06) / 0.14 : 1
                autoreleasepool { save(view, pointer: at, grip: down, fine: fine, to: folder.appendingPathComponent(String(format: "f%04d.png", frame))) }
            }
            frame += 1
            now = Double(frame) / rate
        }
        try? JSONEncoder().encode(marks).write(to: folder.appendingPathComponent("marks.json"))
        print("\(frame) frames")
    }

    private static func save(_ view: StudioView, pointer: CGPoint, grip: Double, fine: Double, to url: URL) {
        let w = Int(size.width * fine), h = Int(size.height * fine)
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        c.translateBy(x: 0, y: CGFloat(h))
        c.scaleBy(x: fine, y: -fine)
        let camera = view.engine.notch
        c.addPath(StudioShape.path(x: size.width / 2, width: camera.width, height: camera.height, radius: 9, flare: 6))
        c.setFillColor(.black)
        c.fillPath()
        view.paint(in: c, width: size.width)
        // The pointer, larger than life: a video is watched small.
        let arrow = CGMutablePath()
        arrow.addLines(between: [(0, 0), (0, 16.6), (3.9, 13), (6.4, 18.7), (9.3, 17.5), (6.8, 11.9), (12, 11.6)].map { CGPoint(x: $0.0, y: $0.1) })
        arrow.closeSubpath()
        c.translateBy(x: pointer.x, y: pointer.y)
        c.scaleBy(x: 1.75 * grip, y: 1.75 * grip)
        c.setShadow(offset: CGSize(width: 0, height: -1.5 * fine), blur: 3 * fine, color: CGColor(gray: 0, alpha: 0.35))
        c.addPath(arrow)
        c.setFillColor(.black)
        c.setStrokeColor(.white)
        c.setLineWidth(1.5)
        c.setLineJoin(.round)
        c.drawPath(using: .fillStroke)
        guard let image = c.makeImage() else { return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
    }
}
