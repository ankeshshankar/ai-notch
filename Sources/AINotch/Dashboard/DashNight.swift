import AppKit
import NotchCore
import SwiftUI

// What stands behind every page: the sky. The street on Today draws its own, in the same colours.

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

// MARK: Words in the air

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
