import SwiftUI

/// A still picture of the street's parts as a view: it is drawn when `key` or its size changes, and costs nothing between.
///
///     StreetStill(key: alerts) { p, size in
///         p.air(width: size.width, foot: size.height, water: 200, edge: size.width, lampX: 300, lampY: 60, lamp: .white)
///         p.lighthouse(x: 300, lampY: 60, foot: size.height - 20, half: 19, lamp: .white)
///     }
///
/// The picture begins in the night or the day of the window, with no sea; `water` moves it up. It is one hidden picture for
/// VoiceOver: say in words what it shows, once.
struct StreetStill<Key: Hashable>: View {
    var key: Key
    /// Where the sea begins, for `air`.
    var water: Double?
    /// What no part covers stays clear.
    var isClear = false
    let draw: @MainActor (inout StreetPicture, CGSize) -> Void
    @Environment(\.displayScale) private var scale
    @Environment(\.colorScheme) private var look
    @Environment(\.dkPicture) private var isPicture
    @StateObject private var kept = StreetStillKept()

    var body: some View {
        GeometryReader { g in
            if let image = kept.image(for: AnyHashable(key), size: g.size, scale: isPicture ? 2 : scale, isDay: look == .light, water: water, isClear: isClear, now: isPicture, draw) {
                Image(decorative: image, scale: isPicture ? 2 : scale).resizable().frame(width: g.size.width, height: g.size.height)
            }
        }
        .accessibilityHidden(true)
    }
}

/// One of the crew before a name, or larger: the same one the chat has everywhere. `size` is its height in points.
struct StreetFace: View {
    var id: String, act = StreetAct.stands, size: CGFloat = 22
    var body: some View {
        // Without ears and antennas it is 14.6 sizes high; those stand out above. With its paws and what it holds up to 20 wide.
        let holds = switch act { case .works, .asks, .stopped, .alarm: true; default: false }, unit = size / 14.6
        StreetStill(key: "\(id) \(act)", isClear: true) { p, box in
            let u = box.height / 21
            p.person(id, act, x: box.width / 2, y: box.height - 0.4 * u, size: u, light: 0.8)
        }
        .frame(width: unit * 30, height: unit * 21)
        .frame(width: size * (holds ? 1.7 : 1.1), height: size, alignment: .bottom)
    }
}

@MainActor final class StreetStillKept: ObservableObject {
    private struct Key: Hashable { var key: AnyHashable, width: Double, height: Double, scale: Double, isDay: Bool }
    private var key: Key?, last: CGImage?, isAsked = false
    /// From this many pixels on, a new picture of the same size is drawn beside the main thread and the last one stays until it is there.
    private static let large = 400_000.0
    private var picture = StreetPicture()

    func image(for key: AnyHashable, size: CGSize, scale: Double, isDay: Bool, water: Double?, isClear: Bool, now: Bool, _ draw: @MainActor (inout StreetPicture, CGSize) -> Void) -> CGImage? {
        let next = Key(key: key, width: size.width, height: size.height, scale: scale, isDay: isDay)
        if next == self.key, last != nil { return last }
        guard size.width >= 1, size.height >= 1 else { return nil }
        guard let renderer = now ? StreetRenderer.now() : StreetRenderer.shared else {
            if !isAsked { isAsked = true; StreetRenderer.prepare { [weak self] r in if r != nil { self?.objectWillChange.send() } } }
            return nil
        }
        picture.begin(width: size.width, height: size.height, scale: scale, isDay: isDay, water: water ?? size.height + 10_000)
        draw(&picture, size)
        let isNew = self.key.map { $0.width != next.width || $0.height != next.height || $0.scale != next.scale || $0.isDay != next.isDay } ?? true
        self.key = next
        if !now, !isNew, last != nil, size.width * size.height * scale * scale > Self.large {
            renderer.imageLater(street: picture, width: Int((size.width * scale).rounded()), height: Int((size.height * scale).rounded()), isClear: isClear) { [weak self] made in
                // Only the newest one counts.
                guard let self, let made, self.key == next else { return }
                self.objectWillChange.send()
                self.last = made
            }
            return last
        }
        last = renderer.image(street: picture, width: Int((size.width * scale).rounded()), height: Int((size.height * scale).rounded()), isClear: isClear)?.image
        return last
    }
}

/// `--dashboard-render street-parts <out.png>`: every part by itself, as another page would draw it.
struct StreetPartsGallery: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            StreetStill(key: "row", water: 330) { p, size in
                let foot = 420.0, w = size.width
                p.air(width: w, foot: foot, water: 330, edge: w - 60, lampX: w - 160, lampY: 70, lamp: .white)
                p.quay(width: w, y: foot - 60, foot: foot, end: w - 60, pools: [(SIMD3(120, 40, 1), StreetGlow.warm)])
                for (i, lamp) in [StreetLamp.off, .red, .amber, .white].enumerated() { p.lighthouse(x: w - 160 - Double(i) * 150, lampY: 70, foot: foot - 56, half: 26, lamp: lamp) }
                p.wall(StreetWall(x: 120, width: 150, eaves: 110, foot: foot - 60, body: StudioKin.all[0].body, light: 1))
                p.window(StreetPane(x: 75, y: 130, width: 90, height: 70, light: 0.9, body: StudioKin.all[0].body, kind: 2, lamp: 1.25))
                p.window(StreetPane(x: 75, y: 215, width: 90, height: 60, light: 0, body: StudioKin.all[0].body))
                p.wall(StreetWall(x: 300, width: 150, eaves: 180, foot: foot - 60, isFlat: true, body: StudioKin.all[1].body))
                p.window(StreetPane(x: 255, y: 200, width: 90, height: 60, light: 0.5, color: StreetGlow.red, body: StudioKin.all[1].body, kind: 3))
                p.fog(480, 200, 60, 60, 1)
                p.front(width: w, y: foot, height: 88)
                for (i, act) in [StreetAct.works(1), .works(2), .works(3), .works(4), .works(5), .asks, .stopped, .alarm, .stands, .sleeps, .glad, .sad].enumerated() { p.person("chat-\(i)", act, x: 60 + Double(i) * 74, y: foot - 3, size: i % 2 == 0 ? 2.4 : 3.4) }
                p.parcel(x: w - 260, y: foot - 3, size: 4, body: StudioKin.all[2].body)
                p.letter(x: w - 170, y: foot - 3, size: 1.9)
                p.pile(x: w - 90, y: foot - 3, size: 1.9, count: 5)
                p.reel(x: w - 30, y: foot - 3, size: 1.75, turn: 0.6)
                p.lantern(x: w - 320, y: foot - 70, size: 2.6)
            }.frame(height: 510)
            HStack(spacing: 12) {
                ForEach(Array([StreetAct.works(1), .works(2), .works(4), .asks, .stopped, .stands, .sleeps].enumerated()), id: \.offset) { i, act in StreetFace(id: "chat-\(i)", act: act) }
                ForEach(Array([StreetAct.works(3), .asks, .stands].enumerated()), id: \.offset) { i, act in StreetFace(id: "chat-\(i)", act: act, size: 44) }
            }.padding(.horizontal, 16)
            Spacer(minLength: 0)
        }.environment(\.dkPicture, true)
    }
}
