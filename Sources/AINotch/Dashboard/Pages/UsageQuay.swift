import SwiftUI

/// A tool whose repositories are not read, day by day: a row of narrow houses on the water, one for each week, with a window for
/// each of its days. The more it was used on a day, the brighter its window. It is drawn once and nothing in it moves.
struct UsageQuay: View {
    let past: UsagePageState.Past
    let tool: String
    /// Why there are no repositories here, in a sentence.
    let why: String
    let measure: UsageMeasure
    let width: CGFloat
    let isBig: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var plain
    /// The window that is pointed at, or reached with the keys.
    @State private var at: Int?

    /// Where everything stands.
    struct Plan: Equatable {
        var slot: CGFloat, floor: CGFloat, weeks: Int, roof: CGFloat, water: CGFloat, names: CGFloat
        init(width: CGFloat, isBig: Bool, weeks all: Int) {
            let least: CGFloat = isBig ? 17 : 11
            weeks = max(min(Int(width / least), all), 1)
            slot = min(width / CGFloat(weeks), isBig ? 24 : 16); floor = isBig ? 15 : 10.5
            roof = isBig ? 12 : 8; water = isBig ? 34 : 20; names = isBig ? 14 : 13
        }
        var ground: CGFloat { roof + 7 * floor + 3 }
        var size: CGSize { CGSize(width: slot * CGFloat(weeks), height: ground + 3 + water + names) }
        func window(_ k: Int) -> CGRect { CGRect(x: CGFloat(k / 7) * slot + slot * 0.2, y: roof + CGFloat(k % 7) * floor + 2, width: slot * 0.6, height: floor - 3.5) }
        func find(_ p: CGPoint) -> Int? {
            let week = Int(p.x / slot), day = Int((p.y - roof) / floor)
            return p.x >= 0 && p.y >= roof && week < weeks && day < 7 ? week * 7 + day : nil
        }
    }
    /// The months, each under the week of its first day; one that would touch the next, or the edge, is left out.
    static func months(_ days: [UsagePageState.Past.Day], _ plan: Plan) -> [(week: Int, id: String)] {
        var found: [(week: Int, id: String)] = []
        for (k, d) in days.enumerated() where d.id.hasSuffix("-01") || k == 0 {
            if let last = found.last, CGFloat(k / 7 - last.week) * plan.slot < 32 { if last.week == 0 { found.removeLast() } else { continue } }
            if CGFloat(plan.weeks - k / 7) * plan.slot >= 24 { found.append((k / 7, d.id)) }
        }
        return found
    }
    /// The weeks there is room for, up to this one.
    static func shown(_ past: UsagePageState.Past, _ plan: Plan) -> [UsagePageState.Past.Day] { Array(past.days.suffix(plan.weeks * 7)) }

    var body: some View {
        let plan = Plan(width: width, isBig: isBig, weeks: max(past.days.count / 7, 1)), days = Self.shown(past, plan), size: CGFloat = isBig ? 12.5 : 11.5
        VStack(alignment: .leading, spacing: 0) {
            PageHeading(title: "Day by day", note: "a house is a week, a window a day", isBig: isBig)
            Canvas { c, _ in Self.draw(&c, days, plan, isDay: scheme == .light) }
                .frame(width: plan.size.width, height: plan.size.height)
                .overlay(alignment: .topLeading) {
                    if let at, days.indices.contains(at), !days[at].isAhead {
                        let r = plan.window(at).insetBy(dx: -2, dy: -2)
                        RoundedRectangle(cornerRadius: 3).stroke(PageInk.strong, lineWidth: 1.5).frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    var next: Int?
                    if case .active(let p) = phase { next = plan.find(p) }
                    if next != at { at = next }
                }
            Text(at.flatMap { days.indices.contains($0) ? Self.words(days[$0], measure) : nil } ?? Self.words(days, measure)).font(.page(size, 500)).foregroundStyle(PageInk.label).lineLimit(1).padding(.top, 5)
            Text(why).font(.page(isBig ? 12 : 11)).foregroundStyle(PageInk.quiet).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
        }
        .frame(width: width, alignment: .topLeading)
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            let last = days.lastIndex { !$0.isAhead } ?? 0
            guard let now = at else { at = last; return .handled }
            at = min(max(now + (press.key == .leftArrow ? -7 : press.key == .rightArrow ? 7 : press.key == .upArrow ? -1 : 1), 0), last)
            return .handled
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("\(tool), day by day").accessibilityValue(Self.words(days, measure)).accessibilityHint(why)
    }

    // MARK: Words

    /// "Mon 14 December".
    private static func date(_ id: String) -> String {
        let d = UsageScanner.date(of: id) ?? Date()
        return d.formatted(.dateTime.weekday(.abbreviated)) + " " + d.formatted(.dateTime.day().month(.wide))
    }
    static func words(_ d: UsagePageState.Past.Day, _ measure: UsageMeasure) -> String {
        d.isAhead ? "" : date(d.id) + ": " + (d.amount.map { $0 > 0 ? measure.sum($0) : "not used" } ?? "not known")
    }
    /// "Most on Mon 14 December: $48 · used on 61 days".
    static func words(_ days: [UsagePageState.Past.Day], _ measure: UsageMeasure) -> String {
        let used = days.filter { ($0.amount ?? 0) > 0 }
        guard let most = used.max(by: { ($0.amount ?? 0) < ($1.amount ?? 0) }) else { return "Not used on any of these days" }
        return "Most on \(date(most.id)): \(measure.sum(most.amount ?? 0)) \u{00B7} used on \(used.count) day\(used.count == 1 ? "" : "s")"
    }

    // MARK: Drawing

    /// How bright a day's window is: never quite dark when it was used at all, and far enough apart to tell a busy day from a quiet one.
    static func light(_ amount: Double?, most: Double) -> Double { guard let amount, amount > 0, most > 0 else { return 0 }; return 0.12 + 0.88 * pow(amount / most, 0.85) }

    private static func draw(_ c: inout GraphicsContext, _ days: [UsagePageState.Past.Day], _ p: Plan, isDay: Bool) {
        let most = days.compactMap(\.amount).max() ?? 0, foot = p.ground, slot = p.slot
        func fill(_ c: GraphicsContext, _ r: CGRect, _ color: SIMD3<Double>, _ alpha: Double = 1, _ radius: CGFloat = 0) { c.fill(Path(roundedRect: r, cornerRadius: radius), with: .color(DashLight.color(color, alpha))) }
        let dark = isDay ? SIMD3(0.27, 0.32, 0.36) : SIMD3(0.030, 0.036, 0.046), lit = isDay ? SIMD3(0.98, 0.60, 0.20) : SIMD3(1, 0.72, 0.38), walls: [SIMD3<Double>] = isDay ? [SIMD3(0.50, 0.54, 0.57), SIMD3(0.56, 0.56, 0.545), SIMD3(0.44, 0.50, 0.54)] : [SIMD3(0.0125, 0.0155, 0.0205), SIMD3(0.0160, 0.0175, 0.0205), SIMD3(0.0105, 0.0140, 0.0190)]
        func glass(_ d: UsagePageState.Past.Day) -> SIMD3<Double> { PageLight.mix(dark, lit, light(d.amount, most: most)) }
        // The water, with what stands at its edge in it.
        let water = CGRect(x: 0, y: foot + 3, width: p.size.width, height: p.water), sea = isDay ? SIMD3(0.50, 0.57, 0.61) : SIMD3(0.006, 0.010, 0.015)
        c.fill(Path(water), with: .linearGradient(Gradient(colors: [DashLight.color(sea, isDay ? 0.75 : 0.9), DashLight.color(sea, 0)]), startPoint: CGPoint(x: 0, y: water.minY), endPoint: CGPoint(x: 0, y: water.maxY)))
        for week in 0..<p.weeks {
            let x = CGFloat(week) * slot, own = days[(week * 7)..<(week * 7 + 7)], isKnown = own.contains { $0.amount != nil }
            // A few shapes of houses, the same ones every time; they stand close, as on a quay.
            let kind = (week * 7 + week / 3) % 5, wall = walls[(week * 5 + week / 4) % 3] * (isKnown ? 1 : isDay ? 1.25 : 0.6), high = p.roof * [0.35, 0.9, 0.55, 1, 0.2][kind], body = CGRect(x: x + 0.5, y: p.roof - 1, width: slot - 1, height: foot - p.roof + 1)
            var house = Path()
            house.move(to: CGPoint(x: body.minX, y: body.maxY)); house.addLine(to: CGPoint(x: body.minX, y: body.minY))
            switch kind {
            case 1, 3: house.addLine(to: CGPoint(x: body.midX, y: p.roof - high)); house.addLine(to: CGPoint(x: body.maxX, y: body.minY))
            case 2: house.addLine(to: CGPoint(x: body.minX, y: p.roof - high)); house.addLine(to: CGPoint(x: body.maxX, y: body.minY - 1))
            default: house.addLine(to: CGPoint(x: body.minX, y: p.roof - high)); house.addLine(to: CGPoint(x: body.maxX, y: p.roof - high)); house.addLine(to: CGPoint(x: body.maxX, y: body.minY))
            }
            house.addLine(to: CGPoint(x: body.maxX, y: body.maxY)); house.closeSubpath()
            c.fill(house, with: .linearGradient(Gradient(colors: [DashLight.color(wall * (isDay ? 1.06 : 1.5), 1), DashLight.color(wall, 1)]), startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: foot)))
            for (k, d) in own.enumerated() where !d.isAhead {
                let r = p.window(week * 7 + k), bright = light(d.amount, most: most)
                if d.amount == nil { c.stroke(Path(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 1), with: .color(DashLight.color(dark, isDay ? 0.5 : 0.8)), lineWidth: 0.75); continue }
                PageLight.fill(&c, r, glass(d), radius: 1, top: bright > 0 ? 0.25 : 0, glow: bright > 0.45 ? bright * 0.22 : 0, isDay: isDay)
            }
            // Seven streaks of light under each house, the lowest window nearest; they break and fade with the way out.
            for (k, d) in own.reversed().enumerated() {
                let bright = light(d.amount, most: most)
                guard bright > 0 else { continue }
                let y = water.minY + 1 + (water.height - 3) * CGFloat(k) / 7, r = p.window(week * 7), shift = CGFloat((week * 3 + k * 5) % 3 - 1) * 0.9
                fill(c, CGRect(x: r.minX + shift, y: y, width: r.width, height: max((water.height / 7) * 0.5, 1)), isDay ? PageLight.mix(sea, lit, 0.75) : lit, bright * (isDay ? 0.55 : 0.5) * (1 - 0.8 * Double(k) / 7), 0.8)
            }
        }
        fill(c, CGRect(x: 0, y: foot, width: p.size.width, height: 3), isDay ? SIMD3(0.33, 0.35, 0.36) : SIMD3(0.045, 0.048, 0.052))
        for m in months(days, p) {
            guard let d = UsageScanner.date(of: m.id) else { continue }
            c.draw(Text(d.formatted(.dateTime.month(.abbreviated))).font(.page(10.5)).foregroundStyle(PageInk.quiet), at: CGPoint(x: CGFloat(m.week) * slot + slot * 0.2, y: p.size.height), anchor: .bottomLeading)
        }
    }
}
