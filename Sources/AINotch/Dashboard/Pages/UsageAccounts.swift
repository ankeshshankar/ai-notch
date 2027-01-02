import DashCore
import NotchCore
import SwiftUI

/// One limit as a thin band: what is left is lit, and by night it throws its light on the air. Nothing left is a red edge.
struct UsageAccountBand: View {
    let part: Double, grow: Double
    let isWeek: Bool, level: AccountRow.Level
    /// Not from now, so its light is out.
    let isOld: Bool
    let height: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    static func light(_ level: AccountRow.Level, isWeek: Bool, isDay: Bool) -> SIMD3<Double> {
        switch level {
        case .red: isDay ? PageLight.red * 0.62 : PageLight.red
        case .amber: isDay ? SIMD3(0.62, 0.24, 0.03) : SIMD3(1, 0.47, 0.10)
        // The week is the one to look at: warm, as the top band. The others are as quiet as the five hours there.
        case .calm: isDay ? (isWeek ? SIMD3(0.10, 0.125, 0.15) : SIMD3(0.25, 0.28, 0.31)) : isWeek ? SIMD3(1, 0.80, 0.53) : SIMD3(0.22, 0.26, 0.31)
        }
    }

    var body: some View {
        GeometryReader { g in
            let day = scheme == .light, w = g.size.width, end = w * min(max(part, 0), 1) * grow, light = Self.light(level, isWeek: isWeek, isDay: day), shape = RoundedRectangle(cornerRadius: height / 2, style: .circular)
            ZStack(alignment: .topLeading) {
                shape.fill(PageInk.track)
                if contrast == .increased { shape.strokeBorder(PageInk.quiet, lineWidth: 1) }
                if part <= 0.001 { shape.strokeBorder(DashLight.color(PageLight.red * (day ? 0.62 : 0.80)), lineWidth: 1.5) } else {
                    // Over it, so that the air takes no room.
                    if !day, !isOld { Color.clear.overlay(alignment: .topLeading) { glow(light * (isWeek || level > .calm ? 0.5 : 0.12), width: w, end: max(end, height)) } }
                    shape.fill(LinearGradient(colors: [DashLight.color(light * (day ? 1 : 1.06)), DashLight.color(light * (day ? 1 : 0.84))], startPoint: .top, endPoint: .bottom))
                        .frame(width: max(end, height)).opacity(isOld ? 0.45 : 1)
                }
            }
            .frame(width: w, height: height, alignment: .topLeading)
        }
        .frame(height: height).allowsHitTesting(false).accessibilityHidden(true)
    }

    /// The air around it, in the drawings the large bands use: they stay as they are and only go with the end.
    private func glow(_ light: SIMD3<Double>, width: CGFloat, end: CGFloat) -> some View {
        let air = UsageBand.air, most = 0.5, bright = max(light.x, light.y, light.z), hue = light / max(bright, 1e-9)
        return Color(.sRGB, red: pow(hue.x, 1 / 1.6), green: pow(hue.y, 1 / 1.6), blue: pow(hue.z, 1 / 1.6))
            .frame(width: width + 2 * air, height: height + 2 * air).mask(UsageBandGlow(height: height, most: most, end: end))
            .opacity(pow(bright / most, 1 / 1.6)).offset(x: -air, y: -air)
    }
}
