import AppKit
import DashCore
import SwiftUI

/// The colours of the branches, the same light as in the street over them: warm is at work, orange waits for you, red
/// looks stuck, and what is over stands back. The chat itself is the moonlit quay the others leave from.
enum BranchInk {
    private static func ink(_ night: Int, _ day: Int, _ nightMore: Int? = nil, _ dayMore: Int? = nil) -> NSColor {
        DK.dynamic(light: DK.hex(day), dark: DK.hex(night), lightContrast: DK.hex(dayMore ?? day), darkContrast: DK.hex(nightMore ?? night))
    }
    /// What `PageGround` is painted with: marks stand free on it.
    static let ground: Color = {
        func flat(_ c: SIMD3<Double>) -> NSColor { let e = DashLight.enc(c); return NSColor(srgbRed: e.x, green: e.y, blue: e.z, alpha: 1) }
        return Color(nsColor: DK.dynamic(light: flat(SIMD3(0.80, 0.785, 0.755)), dark: flat(SIMD3(0.0040, 0.0050, 0.0068)), lightContrast: DK.hex(0xe3e7ea), darkContrast: DK.hex(0x0a0e14)))
    }()
    static let workNS = ink(0xe9cfa2, 0x7d5a24, 0xffe7bd, 0x5c3e10), doneNS = ink(0x65717d, 0x78818a, 0xa2adb8, 0x4b545c), onMarkNS = ink(0x0d1115, 0xffffff)
    static let chat = Color(nsColor: ink(0xc3d0dc, 0x1f2a34, 0xffffff, 0x000000)), work = Color(nsColor: workNS)
    static let you = Color(nsColor: ink(0xff9a2e, 0xb95000, 0xffb765, 0x8a3a00)), stuck = Color(nsColor: ink(0xff6f66, 0xb3261b, 0xff9a92, 0x8a130a))
    static let over = Color(nsColor: ink(0x3d454e, 0xb0aba2, 0x7c8792, 0x6f6a62)), quiet = Color(nsColor: ink(0x7f8a95, 0x68717a, 0xb0bac4, 0x40484f)), done = Color(nsColor: doneNS)
    static let onMark = Color(nsColor: onMarkNS)
    static let read = Color(nsColor: ink(0x73899c, 0x5f7486, 0xa5bacd, 0x3d5264)), edit = Color(nsColor: ink(0xd9bd8b, 0x9a7130, 0xffe0ab, 0x6b4a12)), run = Color(nsColor: ink(0x5db1a4, 0x1f7a6e, 0x8fe0d3, 0x0b5a50))
    /// A state in words.
    static func words(_ kind: BranchState.Kind) -> Color {
        switch kind { case .you: PageInk.need; case .stuck: PageInk.bad; case .working: PageInk.row; case .waiting: PageInk.line; case .done: PageInk.quiet }
    }
}

extension PageRoom {
    /// So low that the picture gives some of its height to the map under it.
    var isShort: Bool { !isBig && h < 720 }
}

/// The picture over the branches: the run as a street that is built from left to right, first the chat's own house, then
/// one for each agent as it starts. Of several chats, a house for each.
struct BranchesStreet {
    var scene = BandScene.empty, size: BandSize
    var quay: CGFloat { CGFloat(size.quay) + DK.bar }
    var ground: CGFloat { CGFloat(size.foot) + DK.bar }

    /// `isLow`: the houses have only their ground floor.
    init(room: PageRoom, isEmpty: Bool, isLow: Bool = false) {
        // Without a map under it the picture has the whole window.
        let quay = isEmpty ? (room.h * 0.76).rounded() : isLow ? 192 : room.pick(272, 206)
        size = BandSize(width: Double(room.w), isBig: isEmpty && room.isBig, quay: Double(quay - DK.bar), foot: Double(quay + room.pick(40, 30) - DK.bar), window: Double(room.h), trim: isLow ? 21 : room.isBig ? 0 : 7)
    }

    /// `end`: the run's last moment. Each has its place from the start, so nobody moves while the run plays again.
    @MainActor init(_ run: BranchRun, chat: String?, at: Double, end: Double, filter: BranchState.Kind?, room: PageRoom) {
        // The floor over an agent's own room has nobody in it: of several chats it is their agents'.
        self.init(room: room, isEmpty: false, isLow: room.isShort)
        let there = Set(run.on(at: at)), all = [BranchRun.chat] + run.on(at: max(at, end)).filter { $0 != BranchRun.chat }.sorted { (run.agents[$0]?.from ?? 0, $0) < (run.agents[$1]?.from ?? 0, $1) }
        place(all.enumerated().map { i, id in
            guard i == 0 || there.contains(id), let a = run.agents[id] else { return nil }
            let kind = run.state(of: id, at: at).kind
            let work = switch run.steps(of: id, at: at).last(where: { $0.sort != .other })?.sort { case .edit: 2; case .run: 3; default: 1 }
            return BandScene.House(id: id, mood: Self.mood(kind, isFailed: a.outcome == .failed), isFlat: i > 0 && id.unicodeScalars.reduce(0) { $0 &* 31 &+ Int($1.value) } % 3 != 0, work: work, like: i == 0 ? chat ?? id : (chat ?? "") + id,
                                   x: 0, width: 0, isMatch: filter == nil || BranchRun.group(kind) == filter)
        }, first: 1.35, room: room)
    }

    /// Several chats at work, each with a window for the agents it has at work.
    @MainActor init(_ s: BranchesLanes.Summary, lanes: BranchesLanes, room: PageRoom) {
        self.init(room: room, isEmpty: s.order.isEmpty)
        place(s.order.map { id in
            guard let run = lanes.models[id]?.run, run.agents[BranchRun.chat].map({ $0.from <= lanes.at }) ?? false else { return nil }
            let at = lanes.at, counts = run.laneCounts(at: at), kids = run.on(at: at).filter { $0 != BranchRun.chat && run.isLive($0, at: at) }
            let kind = run.urgent(at: at).first?.state.kind ?? (counts[.working] ?? 0 > 0 ? .working : run.state(of: BranchRun.chat, at: at).kind)
            return BandScene.House(id: id, mood: Self.mood(kind), isFlat: id.unicodeScalars.reduce(0) { $0 &* 31 &+ Int($1.value) } % 2 != 0, work: 2, kids: kids.prefix(3).map { Self.mood(run.state(of: $0, at: at).kind) }, x: 0, width: 0,
                                   isMatch: lanes.filter.map { counts[$0] ?? 0 > 0 } ?? true)
        }, first: 1, room: room)
    }

    /// Beside each other from the left; a place whose house is not built yet stays free.
    private mutating func place(_ houses: [BandScene.House?], first: Double, room: PageRoom) {
        let n = Double(houses.count) + first - 1, pitch = min(size.widest + size.gap, Double(room.w - 2 * room.pad) / max(n, 1))
        var x = Double(room.pad)
        for (i, house) in houses.enumerated() {
            let wide = pitch * (i == 0 ? first : 1)
            if var house { house.width = max(14, wide - min(size.gap, pitch * 0.2)); house.x = x + house.width / 2; scene.houses.append(house) }
            x += wide
        }
    }
    static func mood(_ kind: BranchState.Kind, isFailed: Bool = false) -> BandScene.Mood { switch kind { case .you: .waiting; case .stuck: .failed; case .working: .working; case .waiting: .paused; case .done: .done } }

    static func spoken(_ what: String, _ counts: [BranchState.Kind: Int]) -> String {
        let all = [BranchState.Kind.you, .stuck, .working, .done].compactMap { k in counts[k].flatMap { $0 > 0 ? BranchCounts.words(k, $0) : nil } }
        return "A street with a house for \(what)" + (all.isEmpty ? "" : ": " + all.joined(separator: ", "))
    }
}

/// The page both boards stand on: the street with the headline over it, the counts on the planks, the map on the ground
/// and the time line at the foot.
struct BranchesFrame<Header: View, Counts: View, Map: View, Foot: View>: View {
    let room: PageRoom
    let street: BranchesStreet
    let words: String
    var picked: String?
    let asks: [AgentsAsk]
    let page: AgentsPageModel
    /// The words beside the house the pointer is on.
    let tag: (String) -> (title: String, line: String, tone: DKTone)?
    let pick: (String) -> Void
    var hasMap = true
    @ViewBuilder var header: Header
    @ViewBuilder var counts: Counts
    @ViewBuilder var map: Map
    @ViewBuilder var foot: Foot
    @State private var hovered: String?
    @Environment(\.dkSmall) private var small

    var body: some View {
        // The map's own margins are inside the page's.
        let left = max(0, room.pad - BranchClock.left(small) + 12), right = max(0, room.pad - (small ? 12 : 18)), isShort = room.isShort, top = street.ground + (isShort ? 5 : 7)
        BandPicture(scene: street.scene, size: street.size, hovered: hovered, picked: picked, words: words, hands: BandHands(over: { if hovered != $0 { hovered = $0 } }, pick: pick)).placed(0, DK.bar)
        PageGround().frame(width: room.w, height: max(room.h - street.ground, 1)).placed(0, street.ground)
        if let picked, let house = street.scene.houses.first(where: { $0.id == picked }) { AgentsUnderline(width: CGFloat(house.width)).placed(CGFloat(house.x - house.width / 2), street.quay + room.pick(7, 6)) }
        HStack(spacing: room.pick(18, 10)) { counts }.frame(height: room.pick(24, 20)).placed(room.pad, street.quay + room.pick(14, 9.5))
        header.frame(width: room.w - 2 * room.pad, alignment: .leading).placed(room.pad, room.pick(76, 59))
        if hasMap {
            VStack(spacing: 0) {
                AgentsAskCard(asks: asks, now: page.now, actions: page.actions).padding(.leading, room.pad - left).padding(.trailing, room.pad - right).padding(.top, room.pick(12, 7))
                map.padding(.top, isShort ? 2 : 4)
                foot.padding(.leading, room.pad - left).padding(.trailing, room.pad - right).padding(.top, isShort ? 4 : 6)
            }
            .frame(width: room.w - left - right, height: max(room.h - top - (isShort ? 10 : room.pick(18, 12)), 60)).placed(left, top)
        } else if !asks.isEmpty {
            AgentsAskCard(asks: asks, now: page.now, actions: page.actions).frame(width: room.w - 2 * room.pad).placed(room.pad, room.pick(182, 138))
        }
        PageTagLayer(tag: hovered.flatMap { id in
            guard let words = tag(id), let house = street.scene.houses.first(where: { $0.id == id }) else { return nil }
            return PageTag(title: words.title, line: words.line, tone: words.tone, at: CGPoint(x: house.x, y: BandEngine.top(house, street.size) + Double(DK.bar)))
        }, width: room.w)
    }
}
