import AppKit
import NotchCore
import SwiftUI

// What stands behind every page: the sky, and the week as one line of light under the bar. The street on Today draws its own
// sky, in the same colours.

/// Light as the pictures add it up (linear), turned into a colour of the screen as their shaders do it.
enum DashLight {
    static func enc(_ c: SIMD3<Double>) -> SIMD3<Double> {
        func one(_ x: Double) -> Double { let x = max(x, 0), k = max(x - 0.55, 0); return pow(min(x, 0.55) + 0.45 * (1 - exp(-k / 0.45)), 1 / 2.2) }
        return SIMD3(one(c.x), one(c.y), one(c.z))
    }
    static func color(_ c: SIMD3<Double>, _ a: Double = 1) -> Color { let e = enc(c); return Color(.sRGB, red: e.x, green: e.y, blue: e.z, opacity: a) }

    /// The sky at its top, at the horizon, and the water.
    struct Sky { var top: SIMD3<Double>, low: SIMD3<Double>, sea: SIMD3<Double> }
    static let night = Sky(top: SIMD3(0.0030, 0.0052, 0.0125), low: SIMD3(0.0105, 0.0215, 0.0375), sea: SIMD3(0.0032, 0.0078, 0.0145))
    static let day = Sky(top: SIMD3(0.42, 0.56, 0.68), low: SIMD3(0.84, 0.82, 0.76), sea: SIMD3(0.24, 0.36, 0.42))
}

/// The sky behind a page: still, so it is one small picture, spread to both sides.
struct DashSky: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        if contrast == .increased { DK.window } else {
            GeometryReader { g in
                if let image = DashSkyPicture.image(height: Int(max(g.size.height, 1)), isDay: scheme == .light) {
                    Image(decorative: image, scale: 1).resizable(resizingMode: .tile)
                }
            }.background(DK.window)
        }
    }
}

@MainActor
private enum DashSkyPicture {
    private static var kept: [String: CGImage] = [:]
    /// From the top of the window to the horizon, with a grain that hides the steps between two dark blues.
    static func image(height: Int, isDay: Bool) -> CGImage? {
        let key = "\(height) \(isDay)"
        if let image = kept[key] { return image }
        let width = 64, sky = isDay ? DashLight.day : DashLight.night
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            let t = pow(Double(y) / Double(height), 1.5), c = DashLight.enc(sky.top + (sky.low - sky.top) * t)
            for x in 0..<width {
                let f = 0.06711056 * Double(x) + 0.00583715 * Double(y), n = (52.9829189 * (f - f.rounded(.down))), grain = n - n.rounded(.down) - 0.5
                for k in 0..<3 { bytes[(y * width + x) * 4 + k] = UInt8(min(max(c[k] * 255 + grain + 0.5, 0), 255)) }
            }
        }
        guard let data = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: data, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        // Sizes on the way of a drag are not worth keeping.
        if kept.count > 6 { kept.removeAll() }
        kept[key] = image
        return image
    }
}

// MARK: The week

/// How much of the weekly limit is left, from 0 to 1; nil is not known.
struct DashWeek: Equatable {
    var left: Double?
    var resetsAt: Double?
    var readAt: Double?

    init(_ limit: TodayLimit? = nil) {
        left = limit.map { min(max(1 - $0.used / 100, 0), 1) }
        resetsAt = limit?.resetsAt; readAt = limit?.readAt
    }
    @MainActor static func live(_ model: ReleaseBoardModel, now: Double) -> DashWeek { DashWeek(model.sessions.flatMap { TodayLimit.live($0, now: now) }) }

    func words(now: Double) -> (title: String, line: String) {
        guard let left else { return ("Weekly limit not known", "") }
        let isOld = readAt.map { now - $0 > TodayLimit.staleAfter } ?? false
        let line = isOld ? "Read at \(DKSource.clock(readAt ?? now))" : resetsAt.map { t in "Starts again " + (Calendar.current.isDate(Date(timeIntervalSince1970: t), inSameDayAs: Date(timeIntervalSince1970: now)) ? "at " : "") + ClockTime.day(t, now: now) } ?? ""
        return ("\(Int((left * 100).rounded()))% of the week is left", line)
    }
}

extension TodayLimit {
    @MainActor static func live(_ sessions: SessionStore, now: Double) -> TodayLimit? {
        guard let l = sessions.claudeLimits, let w = l.weekly, (w.resetsAt ?? .infinity) > now else { return nil }
        return TodayLimit(used: w.usedPercent, resetsAt: w.resetsAt, readAt: l.at)
    }
}

/// The line itself: what is left is lit, with a spark where it ends. A click opens Usage.
struct DashWeekLine: View, Equatable {
    let week: DashWeek
    var now = Date().timeIntervalSince1970
    let open: () -> Void
    @State private var over: CGFloat?
    @FocusState private var focused: Bool

    nonisolated static func == (a: DashWeekLine, b: DashWeekLine) -> Bool { a.week == b.week }

    var body: some View {
        let words = week.words(now: now)
        GeometryReader { g in
            Button(action: open) {
                DashWeekLight(left: week.left ?? 0, known: week.left == nil ? 0 : 1)
                    .animation(.spring(duration: Motion.reduce ? 0 : 0.8, bounce: 0), value: week)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).focused($focused).focusEffectDisabled()
            .overlay { if focused { Capsule().strokeBorder(DK.ring, lineWidth: 2).padding(.horizontal, 14).padding(.vertical, 5) } }
            .onContinuousHover { phase in
                if case .active(let at) = phase { over = at.x } else { over = nil }
            }
            .overlay(alignment: .topLeading) {
                if let x = over ?? (focused ? 140 : nil) {
                    DashTag(title: words.title, line: words.line)
                        .fixedSize().alignmentGuide(.leading) { $0.width / 2 - min(max(x, 110), g.size.width - 110) }.offset(y: 24)
                        .allowsHitTesting(false).transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.12), value: over == nil)
            .accessibilityLabel(words.title).accessibilityValue(words.line).accessibilityHint("Opens Usage")
        }
        .frame(height: DashShellSize.week)
    }
}

struct DashWeekLight: View, Animatable {
    var left: Double
    var known: Double
    var animatableData: AnimatablePair<Double, Double> { get { .init(left, known) } set { left = newValue.first; known = newValue.second } }
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Canvas { c, size in
            let isDay = scheme == .light, y = size.height / 2, from: CGFloat = 20, to = size.width - 20, end = from + (to - from) * left
            func line(_ to: CGFloat) -> Path { Path(roundedRect: CGRect(x: from, y: y - 1.5, width: max(to - from, 0), height: 3), cornerRadius: 1.5) }
            c.fill(line(to), with: .color(isDay ? Color(white: contrast == .increased ? 0.45 : 0.69) : contrast == .increased ? Color(white: 0.5) : DashLight.color(SIMD3(0.030, 0.034, 0.040))))
            guard known > 0.01, left > 0 else { return }
            let low = 1 - left, light = Self.color(low, isDay: isDay)
            if !isDay {
                // Its glow on the air, soft at both ends, and the spark where the week stands now.
                let glow = Color(.sRGB, red: pow(light.x, 1 / 1.7), green: pow(light.y, 1 / 1.7), blue: pow(light.z, 1 / 1.7), opacity: known)
                c.drawLayer { g in g.opacity = 0.42; g.addFilter(.blur(radius: 5)); g.fill(line(end), with: .color(glow)) }
                c.fill(Path(ellipseIn: CGRect(x: end - 7, y: y - 7, width: 14, height: 14)), with: .radialGradient(Gradient(colors: [glow.opacity(0.5), glow.opacity(0.16), glow.opacity(0)]), center: CGPoint(x: end, y: y), startRadius: 0, endRadius: 7))
            }
            c.fill(line(end), with: .color(DashLight.color(light * 0.92, known)))
        }
    }
    /// Pale gold with much of the week left, amber with little, red with nearly nothing.
    static func color(_ low: Double, isDay: Bool) -> SIMD3<Double> {
        func step(_ a: Double, _ b: Double, _ x: Double) -> Double { let t = min(max((x - a) / (b - a), 0), 1); return t * t * (3 - 2 * t) }
        func mix(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ t: Double) -> SIMD3<Double> { a + (b - a) * t }
        if low > 0.9 { return mix(SIMD3(1, 0.46, 0.10), SIMD3(1, 0.13, 0.075), step(0.9, 0.97, low)) }
        return isDay ? SIMD3(0.62, 0.24, 0.03) : mix(SIMD3(1, 0.83, 0.58), SIMD3(1, 0.52, 0.16), step(0.5, 0.86, low))
    }
}

/// A few words beside the pointer.
struct DashTag: View {
    let title: String
    var line = ""
    /// What else there is to say, in the quiet ink.
    var more: [String] = []
    var tone: DKTone?
    /// The most lines each of them may take.
    var most = 3
    /// Its words are no wider than this.
    var widest: CGFloat?
    /// In the street by day it is as light as the walls.
    var isPale = false
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Group { if let widest { words.frame(maxWidth: widest, alignment: .leading).fixedSize() } else { words } }
            .padding(.horizontal, 11).padding(.top, 7).padding(.bottom, 8)
            .background(shape.fill(isPale ? .white : Self.back).shadow(color: .black.opacity(isPale ? 0.14 : 0.45), radius: 12, y: isPale ? 5 : 8))
            .overlay(shape.strokeBorder(isPale ? .black.opacity(contrast == .increased ? 0.6 : 0.10) : .white.opacity(contrast == .increased ? 0.6 : 0.11), lineWidth: 1))
    }
    private var words: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(StudioFont.system(13, 600)).foregroundStyle(isPale ? Color(white: 0.09) : Self.ink)
            if !line.isEmpty { Text(line).font(StudioFont.system(12.5, 400)).foregroundStyle(toned) }
            ForEach(Array(more.enumerated()), id: \.offset) { Text($0.element).font(StudioFont.system(12.5, 400)).foregroundStyle(quiet) }
        }
        .lineLimit(most).fixedSize(horizontal: false, vertical: true)
    }
    private var quiet: Color { isPale ? Color(nsColor: DK.hex(0x5f584f)) : Self.quiet }
    private var toned: Color {
        switch tone {
        case .waiting: isPale ? Color(nsColor: DK.hex(0x8a3f00)) : Self.need
        case .failed: isPale ? Color(nsColor: DK.hex(0xa02218)) : Self.bad
        default: quiet
        }
    }
    // A small dark label by night and by day.
    static let back = Color(red: 0x14 / 255, green: 0x18 / 255, blue: 0x1c / 255), ink = Color.white, quiet = Color(red: 0xc3 / 255, green: 0xc8 / 255, blue: 0xcc / 255)
    static let need = Color(red: 1, green: 0xc3 / 255, blue: 0x6b / 255), bad = Color(red: 1, green: 0x8a / 255, blue: 0x86 / 255)
}
