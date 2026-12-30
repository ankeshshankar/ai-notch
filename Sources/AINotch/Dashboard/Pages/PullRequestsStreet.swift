import SwiftUI

/// The picture over the lists: the quay with a parcel for each pull request, in the lists' order. Failed ones lie before
/// a shed with a red lamp, those to review have the app's mascot with its lantern beside them; then the workshops of the
/// agents whose branches have no pull request yet, the dim pile that waits on others (before a warm shed while its tests
/// run), and at the end what was merged today, dark.
struct PullRequestsStreet {
    enum Part: Int, CaseIterable, Identifiable {
        case yours, coming, waiting, merged
        var id: Int { rawValue }
        var title: String { switch self { case .yours: "Yours to fix or review"; case .coming: "Coming next"; case .waiting: "Waiting on others"; case .merged: "Merged today" } }
    }

    var scene = BandScene.empty, size: BandSize, columns: [PageSpan] = [], rests: [BandPile.Rest] = []
    var quay: CGFloat { CGFloat(size.quay) + DK.bar }
    var ground: CGFloat { CGFloat(size.foot) + DK.bar }
    func column(_ p: Part) -> PageSpan { columns[p.rawValue] }

    @MainActor init(_ s: PullRequestsState, room: PageRoom) {
        let d = s.data, isBig = room.isBig, isEmpty = Self.isEmpty(s)
        // Without a list under it the picture has the whole window.
        let quay = isEmpty ? (room.h * 0.76).rounded() : room.pick(432, 300) + room.extra
        size = BandSize(width: Double(room.w), isBig: isBig, quay: Double(quay - DK.bar), foot: Double(quay + room.pick(40, 30) - DK.bar), window: Double(room.h))
        let gap = room.pick(40, 22), shares: [CGFloat] = isBig ? [452, 232, 318, 230] : [310, 168, 226, 166], free = room.w - 2 * room.pad - 3 * gap
        var x = room.pad
        for share in shares { let w = (free * share / shares.reduce(0, +)).rounded(.down); columns.append(PageSpan(x: x, width: w)); x += w + gap }
        scene.isFog = !s.source.hasData && s.source.isSetUp
        guard s.source.hasData else { return }
        // The one with the lantern, and the reach of its paws up to the first parcel.
        let hostAt = Double(room.pick(31, 21)), hostRoom = Double(room.pick(90, 62)), quayY = size.quay + (isBig ? 4 : 3)
        guard !isEmpty else { scene.host = Double(room.pad + room.pick(60, 42)); scene.isHostGlad = !d.searching; if d.searching { scene.host = nil }; return }

        func stack(_ ids: [String], _ mood: BandScene.Mood, x: Double, room wide: Double, key: String) {
            let pile = BandPile(ids.map { ($0, mood) }, x: x, y: quayY, room: wide, isBig: isBig, key: key)
            scene.parcels += pile.parcels
            if let rest = pile.rest { rests.append(rest) }
        }
        func shed(_ id: String, _ mood: BandScene.Mood, x: Double, _ ids: [String], most: Double) -> Double {
            // Up to three stand before its door, more make it wider.
            let w = min(most, max(room.pick(130, 88), Double(min(ids.count, 6)) * room.pick(36, 24) + 24))
            scene.houses.append(BandScene.House(id: id, mood: mood, isFlat: true, isShed: true, x: x + w / 2, width: w))
            let z = isBig ? 4.6 : 3.1, n = max(1, Int((w - 10) / (z * BandParcel.wide))), first = Double(min(ids.count, n))
            let apart = ids.count > n || ids.count < 2 ? 0 : min(BandPile.clear.lowerBound, max(0, (w - 10) / z / first - BandParcel.wide))
            let pile = BandPile(ids.map { ($0, mood == .failed ? .failed : .working) }, x: x + w / 2 - (first * (BandParcel.wide + apart) - apart) * z / 2, y: quayY + 1, z: z, across: n, rows: 2, apart: apart)
            scene.parcels += pile.parcels
            if pile.parcels.count < ids.count { rests.append(.init(id: id, count: ids.count - pile.parcels.count, x: CGFloat(x + w + 4))); return w + (isBig ? 38 : 30) }
            return w + (isBig ? 16 : 10)
        }

        let yours = column(.yours), end = Double(yours.x + yours.width)
        var at = Double(yours.x)
        if !d.failed.isEmpty { at += shed("shed:failed", .failed, x: at, d.failed.map(\.id), most: Double(yours.width) * (d.review.isEmpty ? 0.7 : 0.4)) }
        // Alone at the margin its lantern needs room too.
        if d.failed.isEmpty, !d.review.isEmpty { at += Double(room.pick(20, 14)) }
        if !d.failed.isEmpty || !d.review.isEmpty { scene.host = at + hostAt; at += hostRoom } else if !d.searching { scene.host = at + Double(room.pick(44, 30)); scene.isHostGlad = true }
        stack(d.review.map(\.id), .waiting, x: at, room: end - at, key: "review")

        let coming = column(.coming)
        if !d.coming.isEmpty {
            let least = room.pick(46, 32), n = min(d.coming.count, max(1, Int((coming.width - (CGFloat(d.coming.count) * least > coming.width ? room.pick(34, 28) : 0)) / least)))
            let pitch = min(size.widest * 0.72 + size.gap, Double(coming.width - (n < d.coming.count ? room.pick(34, 28) : 0)) / Double(n))
            for (i, c) in d.coming.prefix(n).enumerated() {
                scene.houses.append(BandScene.House(id: c.id, mood: .working, isFlat: i % 2 == 1, work: BandPile.hash(c.agent.isEmpty ? c.id : c.agent), like: c.agent, x: Double(coming.x) + pitch * (Double(i) + 0.5) - size.gap / 2, width: max(18, pitch - size.gap)))
            }
            if n < d.coming.count { rests.append(.init(id: "coming", count: d.coming.count - n, x: coming.x + CGFloat(Double(n) * pitch))) }
        }
        let waiting = column(.waiting), rows = d.inReview + d.fixing, tests = rows.filter(\.isTesting)
        at = Double(waiting.x)
        if !tests.isEmpty { at += shed("shed:tests", .working, x: at, tests.map(\.id), most: Double(waiting.width) * (rows.count - tests.count > 3 ? 0.42 : 0.6)) }
        stack(rows.filter { !$0.isTesting }.map(\.id), .idle, x: at, room: Double(waiting.x + waiting.width) - at, key: "waiting")
        stack(s.merged.map(\.id), .done, x: Double(column(.merged).x), room: Double(column(.merged).width), key: "merged")
    }

    /// Nothing at all to list.
    static func isEmpty(_ s: PullRequestsState) -> Bool {
        let d = s.data
        return !s.source.hasData || (d.failed.isEmpty && d.review.isEmpty && d.waiting == 0 && d.requests == nil && d.rest == nil && d.coming.isEmpty && s.merged.isEmpty)
    }

    /// Everything that is open and shown, counted once.
    static func open(_ d: PullRequestsData) -> Int { d.failed.count + d.review.count + d.waiting + (d.requests?.rows.count ?? 0) + (d.rest?.rows.count ?? 0) }

    /// For VoiceOver: the whole picture in one sentence.
    static func spoken(_ s: PullRequestsState) -> String {
        guard s.source.hasData else { return "A quay in fog: your pull requests are not read now" }
        guard !isEmpty(s) else { return "An empty quay: no pull requests" }
        let d = s.data
        let parts = [(d.failed.count, "failed"), (d.review.count, "to review"), (d.coming.count, "that agents work on"), (d.waiting, "waiting on others"), (s.merged.count, "merged today")]
        return "A quay with a parcel for each pull request: " + parts.filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: ", ")
    }
}

/// What stands in the sky: the first thing that needs you, or how it goes.
enum PullRequestsLead: Equatable {
    case failed(PullRequestsData.Failed), review(PullRequestsData.Review), calm(String, String), searching(String), unknown(String)

    static func of(_ s: PullRequestsState) -> PullRequestsLead {
        let d = s.data
        guard s.source.isSetUp else { return .unknown("Pull requests are not set up") }
        guard s.source.hasData else { return .unknown(s.source == .reading ? "Reading your pull requests" : "Your pull requests are not known now") }
        if d.searching {
            let n = PullRequestsStreet.open(d) + s.merged.count + d.coming.count, words = "\u{201C}\(s.query.trimmingCharacters(in: .whitespaces))\u{201D}"
            return .searching(n == 0 ? "Nothing here matches \(words)" : "\(n) \(n == 1 ? "matches" : "match") \(words)")
        }
        if let f = d.failed.first { return .failed(f) }
        if let r = d.review.first { return .review(r) }
        let n = d.waiting
        return .calm("Nothing waits for you", n == 0 ? (PullRequestsStreet.open(d) == 0 ? "No pull request is open." : "No failed tests, and nothing to review.") : "No failed tests, nothing to review. \(AgentsStreet.count(n)) \(n == 1 ? "waits" : "wait") on others.")
    }
    var id: String? { switch self { case .failed(let f): f.id; case .review(let r): r.id; default: nil } }
}
