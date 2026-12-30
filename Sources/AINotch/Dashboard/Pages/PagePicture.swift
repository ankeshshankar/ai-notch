import SwiftUI

// A page's picture made of the street's parts (`Dashboard/Street/StreetParts.swift`). It is drawn when something on it
// changes and costs nothing between. The numbers over it (bars, marks) are drawn by their page.

/// What a picture shows, in the window's points. Two that are equal look the same.
protocol PageScene: Hashable {
    associatedtype Look: Hashable
    /// What fades when it changes: the light of the lamp, an alarm. A new size does not fade.
    var look: Look { get }
    @MainActor func paint(_ p: inout StreetPicture, _ size: CGSize)
}

/// The picture under the bar, down to the ground of the lists. A new look is drawn beside the main thread, and fades in over
/// the old one when it is there.
struct PageStill<Scene: PageScene>: View {
    let scene: Scene
    /// Where the sea begins, from the top of the picture.
    let water: CGFloat
    @StateObject private var kept = PageStillKept<Scene>()
    @Environment(\.displayScale) private var scale
    @Environment(\.colorScheme) private var look
    @Environment(\.dkPicture) private var isPicture

    var body: some View {
        GeometryReader { g in
            ZStack {
                ForEach(kept.pictures(scene, .init(size: g.size, scale: isPicture ? 2 : scale, water: water, isDay: look == .light), now: isPicture)) { p in
                    Image(decorative: p.image, scale: isPicture ? 2 : scale).resizable().frame(width: g.size.width, height: g.size.height).transition(.opacity)
                }
            }
        }
        .accessibilityHidden(true).allowsHitTesting(false)
    }
}

/// The pictures of a page that lie over one another while the newest fades in; at rest there is one.
@MainActor final class PageStillKept<Scene: PageScene>: ObservableObject {
    struct Frame: Hashable { var size: CGSize, scale: CGFloat, water: CGFloat, isDay: Bool }
    struct Shown: Identifiable { let id: Int; let image: CGImage }
    private var shown: [Shown] = [], count = 0, isAsked = false
    private var scene: Scene?, frame: Frame?

    func pictures(_ next: Scene, _ frame: Frame, now: Bool) -> [Shown] {
        guard next != scene || frame != self.frame, frame.size.width >= 1, frame.size.height >= 1 else { return shown }
        guard let renderer = now ? StreetRenderer.now() : StreetRenderer.shared else {
            if !isAsked { isAsked = true; StreetRenderer.prepare { [weak self] r in if r != nil { self?.objectWillChange.send() } } }
            return shown
        }
        var picture = StreetPicture()
        picture.begin(width: frame.size.width, height: frame.size.height, scale: frame.scale, isDay: frame.isDay, water: frame.water)
        next.paint(&picture, frame.size)
        let width = Int((frame.size.width * frame.scale).rounded()), height = Int((frame.size.height * frame.scale).rounded())
        // Only a new look fades: another size, or the day after the night, is there at once.
        let isLook = !now && !shown.isEmpty && frame == self.frame && next.look != scene?.look
        scene = next; self.frame = frame; count += 1
        let id = count
        guard isLook else {
            if let image = renderer.image(street: picture, width: width, height: height)?.image { shown = [Shown(id: id, image: image)] }
            return shown
        }
        renderer.imageLater(street: picture, width: width, height: height) { [weak self] image in
            guard let self, let image, id == self.count else { return }
            withAnimation(.pageLight) { self.objectWillChange.send(); self.shown.append(Shown(id: id, image: image)) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.shown.last?.id == id, self.shown.count > 1 else { return }
                    self.objectWillChange.send(); self.shown = [self.shown[self.shown.count - 1]]
                }
            }
        }
        return shown
    }
}

/// Begins a movement in the next turn of the main loop: what it moves is laid out by then, so the first frame is not a long one.
@MainActor enum PageStart {
    static func next(_ go: @escaping @MainActor () -> Void) { DispatchQueue.main.async { MainActor.assumeIsolated { go() } } }
}
extension Animation {
    /// `pageTurn` for words that fade while a page is laid out anew: they begin together with the picture.
    @MainActor static var pageWords: Animation { .pageTurn.delay(0.03) }
}

extension StreetPicture {
    /// The sky of a page with a lamp in it. The picture begins under the bar, so its sky goes on from the one behind the bar.
    mutating func pageAir(room: PageRoom, foot: CGFloat, water: CGFloat, edge: CGFloat, lamp at: CGPoint, _ lamp: StreetLamp, turn: Double = 0) {
        let part = DK.bar / room.h, top = -water * part / (1 - part)
        put(.sky, 0, 0, room.w, foot + 2, SIMD4(water, edge, foot, top), SIMD4(at.x, at.y, lamp.beam, turn), SIMD4(lamp.color, 0))
    }
    /// A soft light around a point.
    mutating func glow(x: CGFloat, y: CGFloat, reach: CGFloat, strength: Double, color: SIMD3<Double>) {
        put(.prop, x - reach, y - reach, 2 * reach, 2 * reach, SIMD4(2, 0, 0, 0), SIMD4(x, y, reach, reach), SIMD4(strength, 0, 0, 0), SIMD4(StudioLight.shown(color), 0), .zero)
    }
}

/// In a small window the lighthouse's mast ends over the page's picture, under the week's line: this is that end of it.
struct PageMast: View {
    let top: CGFloat, x: CGFloat
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if top < DK.bar {
            Color(.sRGB, red: scheme == .light ? 0.525 : 0.149, green: scheme == .light ? 0.53 : 0.158, blue: scheme == .light ? 0.537 : 0.181)
                .frame(width: 1, height: DK.bar - top).placed(x - 0.5, top).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// The light of a page's lamp on the sky behind the bar: a small soft picture that only adds light, by night.
struct PageLampSky: View {
    let room: PageRoom
    /// In the window's points.
    let at: CGPoint
    let lamp: StreetLamp
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack {
            if scheme == .dark, contrast != .increased, lamp.beam > 0, let image = Self.image(room: room, at: at, lamp: lamp) {
                Image(decorative: image, scale: 1).resizable().interpolation(.high).id("\(lamp)").transition(.opacity.animation(.pageLight))
            }
        }
        .frame(width: room.w, height: DK.bar).allowsHitTesting(false).accessibilityHidden(true)
    }

    private struct Key: Hashable { var w: CGFloat, h: CGFloat, at: CGPoint, lamp: String }
    private static var kept: (key: Key, image: CGImage)?
    private static let step: CGFloat = 4
    /// The same light as in the picture's shader (`streetSky`), as much of it as lies over the sky there.
    private static func image(room: PageRoom, at: CGPoint, lamp: StreetLamp) -> CGImage? {
        let key = Key(w: room.w, h: room.h, at: at, lamp: "\(lamp)")
        if let kept, kept.key == key { return kept.image }
        let w = Int(room.w / step), h = Int((DK.bar / step).rounded(.up))
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        for j in 0..<h {
            let y = (Double(j) + 0.5) * DK.bar / Double(h), t = pow(y / room.h, 1.5), sky = DashLight.night.top + (DashLight.night.low - DashLight.night.top) * t, back = DashLight.enc(sky)
            for i in 0..<w {
                let vx = (Double(i) + 0.5) * room.w / Double(w) - at.x, vy = y - at.y, d = (vx * vx + vy * vy).squareRoot()
                let angle = abs(vy) / (abs(vx) + 7), wide = exp(-pow(angle / 0.105, 2)) * exp(-abs(vx) / 224) * min(1, max(0, abs(vx) / 20))
                let front = DashLight.enc(sky + lamp.color * (lamp.beam * (0.20 * exp(-d / 17) + 0.045 * exp(-d / 75) + 0.17 * wide)))
                let add = max((front - back).max() / max(1 - back.min(), 0.01), 0), o = (j * w + i) * 4
                for k in 0..<3 { bytes[o + k] = UInt8(min(max((front[k] - back[k] * (1 - add)) * 255 + 0.5, 0), 255)) }
                bytes[o + 3] = UInt8(min(max(add * 255 + 0.5, 0), 255))
                for k in 0..<3 { bytes[o + k] = min(bytes[o + k], bytes[o + 3]) }
            }
        }
        guard let data = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        kept = (key, image)
        return image
    }
}
