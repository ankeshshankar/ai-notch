import DashCore
import SwiftUI

// The way out, as one still picture: the parcels that wait on the quay, the houses of Dev and Stage, and the lighthouse
// that is Production. It is made anew only when something in it changed. What the pointer or a click marks lies over it.

struct ReleasesScene: View {
    let plan: ReleasesPlan
    let look: Look

    struct Look: Hashable {
        var parcels: [ReleasesParcel] = []
        /// Dev, Stage and Production: Backend, iPhone app and Android app in each.
        var lights: [[ReleasesLight]] = []
        var health = ReleasesHealth.unknown
        /// The changes are not read: 1 not at all, less when a part of them is missing.
        var fog = 0.0
        /// Where that fog begins: behind the last parcel that is known.
        var fogFrom = 0.0
    }
    private struct Key: Hashable { var look: Look, quay: Double }

    var body: some View {
        let plan = plan, look = look
        StreetStill(key: Key(look: look, quay: plan.quay)) { p, size in Self.draw(&p, look, plan, size) }
            .frame(width: plan.width, height: plan.ground)
            // It joins the window's own sky under the line of the week.
            .mask { VStack(spacing: 0) { LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 56); Color.black } }
            .background(alignment: .bottom) { ReleasesBareQuay(end: plan.quayEnd).frame(height: plan.strip) }
    }

    static let warm = StreetGlow.warm
    private static func color(_ lamp: ReleasesLight.Lamp) -> SIMD3<Double> { switch lamp { case .off, .warm: warm; case .amber: StreetGlow.amber; case .red: StreetGlow.red } }
    /// Plain paper: what a parcel holds is in its row, not in its colour.
    static func paper(_ one: ReleasesParcel, isDay: Bool) -> SIMD3<Double> {
        let k = 0.88 + 0.06 * Double(Int(one.id.utf8.reduce(0) { ($0 &* 31 &+ UInt32($1)) & 0xffff }) % 5)
        return SIMD3(0.44, 0.315, 0.20) * k * (isDay ? 0.8 : 1)
    }

    private static func draw(_ p: inout StreetPicture, _ look: Look, _ plan: ReleasesPlan, _ size: CGSize) {
        let big = plan.isBig, q = plan.quay, tower = plan.middle(2)
        let lamp: StreetLamp = switch look.health { case .well: .white; case .look: .amber; case .bad: .red; case .unknown: .off }
        p.lights([], ambient: p.ambient)
        p.put(.sky, 0, 0, size.width, size.height + 2, SIMD4(plan.horizon, plan.quayEnd, size.height, -DK.bar), SIMD4(tower, plan.lampY, lamp.beam, 0), SIMD4(lamp.color, 0))
        p.lighthouse(x: tower, lampY: plan.lampY, foot: q + 4, half: plan.half, lamp: lamp)
        for i in 0..<2 {
            p.wall(StreetWall(x: plan.middle(i), width: plan.houseWide, eaves: plan.eaves, foot: q, roof: plan.roof, body: i == 0 ? SIMD3(0.150, 0.146, 0.140) : SIMD3(0.128, 0.140, 0.156), light: 0.25))
        }
        var lit: [(at: SIMD4<Double>, color: SIMD3<Double>)] = [], pools: [(at: SIMD3<Double>, color: SIMD3<Double>)] = []
        for (place, rows) in look.lights.enumerated() {
            for (row, light) in rows.enumerated() {
                let w = plan.window(place, row), color = color(light.lamp), isOn = light.lamp != .off
                var pane = StreetPane(x: w.x, y: w.y, width: w.wide, height: w.high)
                pane.color = color
                pane.light = isOn ? (light.lamp == .warm ? 0.92 : p.isDay ? 0.66 : 0.88) : 0
                pane.frame = plan.pick(2, 1.5); pane.lamp = light.lamp == .warm ? plan.pick(0.85, 0.6) * (place == 2 ? 0.7 : 1) : 0
                p.window(pane)
                if isOn {
                    lit.append((SIMD4(plan.middle(place), w.y + w.high, plan.pick(84, 58), 0), color * 0.5))
                    if row == 2, place < 2 { pools.append((SIMD3(plan.middle(place), plan.pick(54, 36), 0.5), color)) }
                }
            }
        }
        p.quay(width: size.width, y: q, foot: size.height, end: plan.quayEnd, pools: pools)
        // What has arrived stands in its window.
        for (place, rows) in look.lights.enumerated() {
            for (row, light) in rows.enumerated() where light.isThere {
                let w = plan.window(place, row), z = plan.pick(2.3, 1.7) * (place == 2 ? 0.8 : 1)
                p.lights([(SIMD4(plan.middle(place), w.y + w.high * 0.3, plan.pick(70, 48), 0), (light.lamp == .off ? StreetGlow.lamp * 0.55 : color(light.lamp) * (p.isDay ? 0.9 : 0.18)))], ambient: p.ambient)
                p.parcel(x: plan.middle(place), y: w.y + w.high - 1, size: z, body: SIMD3(0.44, 0.315, 0.20) * (p.isDay ? 0.5 : light.lamp == .off ? 1 : 0.5))
            }
        }
        // The parcels in the light of the lanterns over the quay, and a red one gives its own.
        let bad = look.parcels.filter(\.isBad).prefix(3).map { (at: SIMD4($0.x, $0.y - plan.parcel * 4, plan.pick(64, 44), 0), color: StreetGlow.red * (p.isDay ? 0 : 0.22)) }
        let wide = plan.parcelsEnd - plan.pad, over = q - plan.pick(150, 100)
        let lanterns = look.parcels.isEmpty ? [] : [0.08, 0.36, 0.64, 0.92].map { (at: SIMD4(plan.pad + wide * $0, over, plan.pick(260, 175), 0), color: StreetGlow.lamp * (p.isDay ? 0.06 : 0.55)) }
        p.lights(lanterns + bad, ambient: p.ambient)
        for one in look.parcels.reversed() { p.parcel(x: one.x, y: one.y, size: plan.parcel, body: paper(one, isDay: p.isDay), isFailed: one.isBad) }
        p.lights([], ambient: p.ambient)
        if look.fog > 0 {
            let from = max(look.fogFrom, plan.pad), wide = max(plan.parcelsEnd - from, plan.pick(90, 60))
            p.fog(from + wide / 2, q - plan.pick(26, 17), wide / 2, plan.pick(46, 31), look.fog)
        }
        for (place, rows) in look.lights.enumerated() {
            for (row, light) in rows.enumerated() where light.fog > 0 {
                let w = plan.window(place, row)
                p.fog(plan.middle(place), w.y + w.high / 2, (place == 2 ? plan.half * 1.7 : plan.houseWide * 0.56), plan.storey * 0.42, light.fog)
            }
        }
        if look.health == .unknown { p.fog(tower, plan.lampY, plan.half * 1.7, plan.pick(34, 23), big ? 0.75 : 0.7) }
    }
}

/// The second words in the picture: over the bright water and the concrete of the day the lists' grey would be too weak.
enum ReleasesInk {
    static let detail = Color(nsColor: DK.dynamic(light: DK.hex(0x2b3237), dark: DK.hex(0xb9bfc4), lightContrast: DK.hex(0x000000), darkContrast: DK.hex(0xe2e5e8)))
}

/// The quay without a graphics processor, and until the picture is there.
private struct ReleasesBareQuay: View {
    let end: Double
    @Environment(\.colorScheme) private var scheme
    var body: some View { DashLight.color(scheme == .light ? SIMD3(0.42, 0.40, 0.37) : SIMD3(0.011, 0.012, 0.014)).frame(width: max(0, end)).frame(maxWidth: .infinity, alignment: .leading) }
}

/// What the pointer, a click or the keys mark in the picture: the parcel stands in more light, a window has a ring.
struct ReleasesMarks: View {
    let plan: ReleasesPlan
    let parcels: [ReleasesParcel]
    let over: [ReleasesPick], picked: ReleasesPick?

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(parcels.filter { isMarked(.change($0.id)) }) { one in
                let r = plan.parcel * 14
                StreetStill(key: "\(one.isBad) \(plan.parcel)", isClear: true) { p, size in
                    p.lights([(SIMD4(size.width / 2, size.height * 0.2, size.width, 0), StreetGlow.lamp * 1.5)], ambient: p.ambient)
                    p.parcel(x: size.width / 2, y: size.height * 0.8, size: plan.parcel, body: ReleasesScene.paper(one, isDay: p.isDay), isFailed: one.isBad, hover: 1)
                }
                .frame(width: 2 * r, height: 2 * r).offset(x: one.x - r, y: one.y - 1.6 * r)
                .transition(.opacity)
                if picked == .change(one.id) {
                    Capsule().fill(DK.ring).frame(width: plan.slot * 0.5, height: 3).offset(x: one.x - plan.slot * 0.25, y: plan.quay + plan.pick(4, 3)).transition(.opacity)
                }
            }
            ForEach(ReleasesPlace.allCases, id: \.self) { place in
                ForEach(0..<3, id: \.self) { row in
                    let pick = ReleasesPick.part(place, ReleasesReach.names[row]), w = plan.window(place.index, row), isPicked = picked == pick
                    RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(isPicked ? DK.ring : IssuesInk.head.opacity(0.75), lineWidth: isPicked ? 2 : 1.5)
                        .frame(width: w.wide + 10, height: w.high + 10).offset(x: w.x - 5, y: w.y - 5)
                        .opacity(isMarked(pick) ? 1 : 0)
                }
            }
        }
        .frame(width: plan.width, height: plan.ground, alignment: .topLeading)
        .animation(.dashSnappy, value: over).animation(.dashSnappy, value: picked)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
    private func isMarked(_ p: ReleasesPick) -> Bool { picked == p || over.contains(p) }
}

extension ReleasesPlace { var index: Int { switch self { case .dev: 0; case .stage: 1; case .production: 2 } } }

/// What is pointed at and what is opened: only what shows it is made again.
@MainActor final class ReleasesTouch: ObservableObject {
    @Published var over: ReleasesPick?
    @Published var picked: ReleasesPick?
    /// The pointer is on the thing in the picture, not on its row: a card says what it is.
    @Published var isOnPicture = false
    /// The keys or a click in the picture chose the one that is opened: its list brings its row into view.
    @Published var isFollowed = false
    func point(_ p: ReleasesPick?, inPicture: Bool) {
        if p != nil, p != over, isFollowed { isFollowed = false }
        if over != p { over = p }
        if isOnPicture != (inPicture && p != nil) { isOnPicture = inPicture && p != nil }
    }
    func leave(_ p: ReleasesPick) { if over == p { point(nil, inPicture: false) } }
    func toggle(_ p: ReleasesPick?, inPicture: Bool = false) { if isFollowed != inPicture { isFollowed = inPicture }; picked = picked == p ? nil : p }
}

// MARK: The parts' names beside their windows

struct ReleasesLabels: View {
    let snapshot: ReleasesSnapshot, plan: ReleasesPlan
    var body: some View {
        ForEach(snapshot.panels) { panel in
            ForEach(Array(panel.rows.enumerated()), id: \.element.id) { i, row in
                ReleasesLabel(row: row, plan: plan)
                    .frame(width: plan.labelWide(panel.place.index), height: plan.storey, alignment: .leading)
                    .offset(x: plan.labelLeft(panel.place.index), y: plan.floorY(i) - plan.storey / 2)
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct ReleasesLabel: View {
    let row: ReleasesRow, plan: ReleasesPlan
    var body: some View {
        let size: CGFloat = plan.isBig ? 13 : 12
        VStack(alignment: .leading, spacing: plan.isBig ? 1 : 0) {
            ViewThatFits(in: .horizontal) {
                name(size, inOne: true).fixedSize()
                name(size - 0.5, inOne: true).fixedSize()
                if plan.isBig { name(size - 1, inOne: true).fixedSize() }
                // A commit's number says what it is without the word; then the version goes under its name.
                if let v = row.version, v.hasPrefix("commit ") { name(size - 0.5, v.dropFirst(7), inOne: true).fixedSize() }
                name(size - 0.5, inOne: false)
            }
            DKWords(row.detail, else: ReleasesWords.shorter(row.detail), bad: row.tone == .failed ? row.detail : nil).font(StudioFont.system(plan.isBig ? 12 : 11, 450).monospacedDigit())
                .foregroundStyle(row.tone == .waiting ? DK.amber : ReleasesInk.detail).frame(height: plan.isBig ? 16 : 14)
            if let f = row.fraction { ReleasesBar(fraction: f).frame(maxWidth: plan.pick(120, 96)).padding(.top, plan.isBig ? 4 : 2) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private func name(_ size: CGFloat, _ version: Substring? = nil, inOne: Bool) -> some View {
        let n = Text(row.name).font(StudioFont.system(size, 600)).foregroundStyle(IssuesInk.title), v = Text(version ?? row.version?[...] ?? "").font(StudioFont.system(size, 450).monospacedDigit()).foregroundStyle(IssuesInk.agent)
        if row.version == nil { n.lineLimit(1) }
        else if inOne { HStack(spacing: 5) { n; v }.lineLimit(1) }
        else { VStack(alignment: .leading, spacing: 0) { n; v.truncationMode(.middle) }.lineLimit(1) }
    }
}

/// How far something on its way is, in the warm light it has in the picture.
struct ReleasesBar: View {
    let fraction: Double
    var height: CGFloat = 3
    static let warm = Color(nsColor: DK.dynamic(light: DK.hex(0xb0620c), dark: DK.hex(0xf2be7e)))
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(DK.ink(0.14))
                Capsule().fill(Self.warm).frame(width: max(height, g.size.width * min(max(fraction, 0), 1)))
            }
        }
        .frame(height: height).accessibilityHidden(true)
    }
}

// MARK: What the pointer and VoiceOver find

struct ReleasesReach: View {
    static let names = ["Backend", "iPhone app", "Android app"]
    let snapshot: ReleasesSnapshot, plan: ReleasesPlan
    let parcels: [ReleasesParcel], changes: [ReleasesChange]
    let touch: ReleasesTouch
    let picked: ReleasesPick?

    var body: some View {
        let top = plan.quay - 2 * plan.layer - plan.pick(44, 30)
        ZStack(alignment: .topLeading) {
            Color.clear.contentShape(Rectangle())
                .onContinuousHover(coordinateSpace: .local) { phase in
                    guard case .active(let at) = phase, let id = parcel(at, top) else { if touch.over?.isChange == true || touch.over == nil { touch.point(nil, inPicture: false) }; return }
                    touch.point(.change(id), inPicture: true)
                }
                .gesture(SpatialTapGesture().onEnded { tap in touch.toggle(parcel(tap.location, top).map { .change($0) }, inPicture: true) })
                .frame(width: plan.parcelsEnd, height: plan.quay + 6 - top).offset(y: top)
                .accessibilityHidden(true)
            ForEach(snapshot.panels) { panel in
                ForEach(Array(panel.rows.enumerated()), id: \.element.id) { i, row in
                    let one = Part(place: panel.place, row: row, box: plan.spot(panel.place.index, i), isPicked: picked == .part(panel.place, row.name))
                    DashKept.view(one) { part(one) }
                }
            }
            ForEach(parcels) { one in
                if let c = changes.first(where: { $0.id == one.id }) {
                    let isPicked = picked == .change(one.id)
                    DashKept.view(Parcel(parcel: one, change: c, plan: plan, isPicked: isPicked)) {
                        Color.clear.frame(width: plan.slot, height: plan.layer).offset(x: one.x - plan.slot / 2, y: one.y - plan.layer)
                            .allowsHitTesting(false).accessibilityElement()
                            .accessibilityLabel("\(c.full). \(ReleasesWords.line(c))").accessibilityAddTraits(isPicked ? [.isButton, .isSelected] : .isButton)
                            .accessibilityHint("Opens it at the right").accessibilityAction { touch.toggle(.change(one.id), inPicture: true) }
                    }
                }
            }
        }
        .frame(width: plan.width, height: plan.ground, alignment: .topLeading)
    }

    // A pick changes two of them, so only those are made again.
    private struct Part: Equatable { var place: ReleasesPlace, row: ReleasesRow, box: ReleasesPlan.Box, isPicked: Bool }
    private struct Parcel: Equatable { var parcel: ReleasesParcel, change: ReleasesChange, plan: ReleasesPlan, isPicked: Bool }

    private func part(_ one: Part) -> some View {
        let place = one.place, row = one.row, box = one.box, pick = ReleasesPick.part(place, row.name)
        return Color.clear.contentShape(Rectangle())
            .onHover { inside in if inside { touch.point(pick, inPicture: true) } else { touch.leave(pick) } }
            .onTapGesture { touch.toggle(pick) }
            .contextMenu { if let url = row.url { Button("Open in browser") { SafeLink.open(url, for: row.link) } } }
            .frame(width: box.wide, height: box.high).offset(x: box.x, y: box.y)
            .accessibilityElement()
            .accessibilityLabel(["\(place.title), \(row.name)", row.version, row.detail].compactMap(\.self).joined(separator: ", ")).accessibilityHint(row.help)
            .accessibilityAddTraits(one.isPicked ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { touch.toggle(pick) }
            .accessibilityActions { if let url = row.url { Button("Open in browser") { SafeLink.open(url, for: row.link) } } }
    }
    /// The parcel whose room the pointer is in; the one on top where two are close.
    private func parcel(_ at: CGPoint, _ top: Double) -> String? {
        let y = at.y + top
        return parcels.last { abs($0.x - at.x) <= plan.slot / 2 && y <= $0.y + 6 && y >= $0.y - plan.layer - 2 }?.id
    }
}

/// The card over what is under the pointer.
struct ReleasesCard: View {
    let title: String, line: String, tone: DKTone
    /// The middle and the top of what it belongs to.
    let x: Double, top: Double
    let plan: ReleasesPlan
    @State private var size = CGSize.zero

    var body: some View {
        let above = top - size.height - 6
        DashTag(title: title, line: line, tone: tone)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .frame(width: 320, alignment: .topLeading)
            .offset(x: min(max(x - size.width / 2, 14), plan.width - size.width - 14), y: max(above, 4))
            .opacity(size == .zero ? 0 : 1)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}
