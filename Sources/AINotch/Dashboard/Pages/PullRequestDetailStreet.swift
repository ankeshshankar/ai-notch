import ReviewCore
import SwiftUI

/// The picture over one pull request, and where everything of its page stands. The pipeline is a row of sheds, a door for
/// each step: a light stays on behind what passed, the open pull request's parcel stands before the step it is at. Beside
/// them the reviewer's house, and before it the app's mascot with its lantern while something waits for you. The other
/// pull requests lie at the left, over their list.
struct PullRequestDetailStreet {
    typealias Step = PullRequestDetailState.Pipeline.Step
    var scene = BandScene.empty, size: BandSize
    var side: PageSpan?, pipeline: PageSpan?, review: PageSpan, words: PageSpan, answer: PageSpan
    var rests: [BandPile.Rest] = []
    var quay: CGFloat { CGFloat(size.quay) + DK.bar }
    var ground: CGFloat { CGFloat(size.foot) + DK.bar }
    /// Beside the list: the whole of it, for a part that is open.
    var main: PageSpan { PageSpan(x: pipeline?.x ?? review.x, width: review.x + review.width - (pipeline?.x ?? review.x)) }

    static let parcel = "open", reviewer = "review"
    static func door(_ step: Int) -> String { "step:\(step)" }
    static func top(_ room: PageRoom) -> CGFloat { room.pick(90, 73) }

    @MainActor init(_ s: PullRequestDetailState, mode: PullRequestDetailUI.Mode, room: PageRoom) {
        let isBig = room.isBig, tall = mode == .report || mode == .chat, isListed = room.w - 2 * room.pad >= 1040, gap = room.pick(40, 24)
        var x = room.pad
        if isListed { let w = room.pick(262, 236); side = PageSpan(x: x, width: w); x += w + gap }
        let free = room.w - room.pad - x
        if s.pipeline.kind != .branch { let w = (free * (s.pipeline.kind == .passed ? 0.42 : 0.47)).rounded(); pipeline = PageSpan(x: x, width: w); x += w + gap }
        review = PageSpan(x: x, width: room.w - room.pad - x)
        // In the sky: what it is at the left, what to do about it at the right.
        if pipeline == nil { let w = min(free * 0.5, 480); answer = PageSpan(x: room.w - room.pad - w, width: w) } else { answer = review }
        words = PageSpan(x: room.pad, width: answer.x - gap - room.pad)
        size = BandSize(width: Double(room.w), isBig: isBig, quay: 0, foot: 0, window: Double(room.h))
        let sky = max(PRDetailWords.height(s, width: words.width, isBig: isBig), PRDetailAnswer.height(s, width: answer.width, isBig: isBig, tall: tall))
        // The report needs the room itself: then the picture is only its parcels.
        let isUnder = PRDetailAnswer.reach(s, width: answer.width, isBig: isBig) > answer.width - room.pick(118, 80) - 14
        let high: CGFloat = tall ? room.pick(52, 38) : isUnder ? room.pick(146, 96) : room.pick(112, 72), least = tall ? 0 : room.pick(372, 244) + room.extra * 0.7
        let quay = min(max(least, Self.top(room) + sky + room.pick(12, 8) + high), room.h * 0.64).rounded()
        size.quay = Double(quay - DK.bar); size.foot = Double(quay + room.pick(40, 30) - DK.bar)
        lay(s, tall: tall, isBig: isBig, room: room)
    }

    @MainActor private mutating func lay(_ s: PullRequestDetailState, tall: Bool, isBig: Bool, room: PageRoom) {
        let y = size.quay + (isBig ? 4 : 3), z = isBig ? 5.6 : 4.0
        if let side {
            let others = s.side.all.filter { $0.id != s.side.selected }
            let pile = BandPile(others.map { ($0.id, Self.mood($0.tone)) }, x: Double(side.x), y: y, room: Double(side.width), isBig: isBig, rows: tall ? 1 : 4)
            scene.parcels += pile.parcels
            if let rest = pile.rest { rests.append(rest) }
        }
        func open(_ x: Double) { scene.parcels.append(.init(id: Self.parcel, like: s.id, mood: .waiting, x: x, y: y + 2, size: z)) }
        let asks = Self.asks(s)
        // Over the report there is no room for a lantern.
        guard !tall else { open(Double((pipeline ?? review).x) + 3.4 * z); return }
        if let pipeline {
            let p = s.pipeline, end = Double(isBig ? 52 : 38), wide = Double(pipeline.width) - end
            switch p.kind {
            case .reading, .unread: scene.isFog = true
            default: break
            }
            let least = isBig ? 26.0 : 22, n = min(p.steps.count, max(1, Int(wide / least))), pitch = min(wide / Double(max(n, 1)), isBig ? 112 : 84)
            // More steps than doors: the first ones, up to where it is now, give way.
            let at = Self.place(p.steps), from = max(0, min(at - n + 1, p.steps.count - n)), shown = Array(p.steps.dropFirst(from).prefix(n))
            for (i, step) in shown.enumerated() {
                scene.houses.append(.init(id: Self.door(step.id), mood: Self.mood(step.state), isFlat: true, isShed: true, x: Double(pipeline.x) + pitch * (Double(i) + 0.5) - 2, width: pitch - 4))
            }
            if p.steps.isEmpty { open(Double(pipeline.x) + 3.4 * z) }
            else if at < p.steps.count { open(Double(pipeline.x) + pitch * (Double(at - from) + 0.5) - 2) }
            else { open(Double(pipeline.x) + pitch * Double(n) + 3.9 * z) }
        }
        // At the far end: the sky over it is free, and the lantern stands under the buttons.
        let house = isBig ? 118.0 : 80, rx = Double(review.x + review.width) - house / 2
        if pipeline == nil { open(Double(review.x) + 3.4 * z) }
        scene.houses.append(.init(id: Self.reviewer, mood: Self.mood(s.review.kind), isFlat: true, work: 1, like: "reviewer", x: rx, width: house))
        if asks { scene.host = rx - house / 2 - (isBig ? 40 : 27) }
    }

    /// The step it is at: the failed one, the running one, the first that has not run. Behind the last when all passed.
    static func place(_ steps: [Step]) -> Int { steps.firstIndex { $0.state == .failed } ?? steps.firstIndex { $0.state == .running } ?? steps.firstIndex { $0.state != .passed } ?? steps.count }
    static func mood(_ s: PipelineFacts.Step.State) -> BandScene.Mood { switch s { case .passed: .paused; case .failed: .failed; case .running: .working; case .stopped, .waiting, .notRun: .idle } }
    static func mood(_ t: DKTone) -> BandScene.Mood { switch t { case .waiting: .waiting; case .working: .working; case .done: .done; case .failed: .failed; case .idle: .idle } }
    private static func mood(_ k: PullRequestDetailState.Review.Kind) -> BandScene.Mood {
        switch k { case .running: .working; case .queued: .paused; case .failed: .failed; case .ready, .noFiles: .done; case .notReviewed, .cancelled: .idle }
    }
    /// One of the buttons in the sky is for you to press.
    static func asks(_ s: PullRequestDetailState) -> Bool {
        guard !s.verdict.busy else { return false }
        if let agent = s.agent, [.terminal, .question, .permission].contains(agent.kind) { return true }
        return s.verdict.approve != nil || s.verdict.requestChanges || s.verdict.reviewAgain != nil || s.failed?.brief != nil
    }

    /// For VoiceOver: the whole picture in one sentence.
    static func spoken(_ s: PullRequestDetailState) -> String {
        let steps = s.pipeline.steps, at = place(steps)
        let where_ = switch s.pipeline.kind {
        case .branch: "before the reviewer\u{2019}s house"
        case .reading, .unread: "in fog: the pipeline is not known now"
        case .none: "on the quay: no pipeline has run"
        case .passed: "behind the last door: every step passed"
        case .steps: at < steps.count ? "before door \(at + 1) of \(steps.count), \(steps[at].name)" : "behind the last door"
        }
        return "The pull request\u{2019}s parcel \(where_)"
    }
}

/// A list's place from side to side.
struct PageSpan: Equatable { var x: CGFloat, width: CGFloat }

/// Parcels on the quay, beside each other or as a stack when they are many: each one lies over the gap between two others.
struct BandPile {
    /// What lies there and is not drawn one by one.
    struct Rest: Identifiable { var id: String, count: Int, x: CGFloat }
    var parcels: [BandScene.Parcel] = [], rest: Rest?
    /// Side by side on the ground they stand clear of each other, so much of their own size at least and at most; in a pile
    /// they lie close.
    static let clear = 1.6...2.6

    init(_ all: [(id: String, mood: BandScene.Mood)], x: Double, y: Double, room wide: Double, isBig: Bool, key: String = "rest", rows most: Int = 4) {
        guard !all.isEmpty, wide > 20 else { self.init([], x: x, y: y, z: 1, across: 0, rows: 0); return }
        let sizes = (isBig ? [6.4, 5.4, 4.6, 3.9] : [4.4, 3.7, 3.1, 2.7]).enumerated().map { (z: $1, rows: min($0 + 1, most)) }
        func across(_ z: Double, _ rows: Int, _ w: Double) -> Int { let least = rows == 1 ? Self.clear.lowerBound : 0; return max(1, Int((w / z + 0.4 + least) / (BandParcel.wide + least))) }
        func count(_ n: Int, _ rows: Int) -> Int { (0..<rows).reduce(0) { $0 + max(0, n - $1) } }
        let fits = sizes.first { count(across($0.z, $0.rows, wide), $0.rows) >= all.count }
        // A number says how many more there are.
        var (z, rows) = fits ?? sizes[sizes.count - 1], n = across(z, rows, fits == nil ? wide - (isBig ? 34 : 28) : wide)
        // All would lie on the ground and touch: with a gap where there is room for it, else one on the other.
        if rows > 1, all.count <= n {
            if (wide / z + 0.4 - Double(all.count) * BandParcel.wide) / Double(max(1, all.count - 1)) >= Self.clear.lowerBound { rows = 1 }
            else { n = (1...n).first { count($0, rows) >= all.count } ?? n }
        }
        let apart = rows > 1 ? 0 : all.count > 1 && all.count <= n ? min(Self.clear.upperBound, (wide / z + 0.4 - Double(all.count) * BandParcel.wide) / Double(all.count - 1)) : Self.clear.lowerBound
        self.init(all, x: x, y: y, z: z, across: n, rows: rows, apart: apart)
        if parcels.count < all.count { rest = Rest(id: key, count: all.count - parcels.count, x: CGFloat(x + (Double(n) * (BandParcel.wide + apart) - apart) * z + 5)) }
    }
    init(_ all: [(id: String, mood: BandScene.Mood)], x: Double, y: Double, z: Double, across n: Int, rows: Int, apart: Double = 0) {
        var i = 0
        for row in 0..<rows {
            for c in 0..<max(0, n - row) where i < all.count {
                // Nobody put them down with a ruler.
                let off = Double(Self.hash(all[i].id)) / 3 - 0.5
                parcels.append(BandScene.Parcel(id: all[i].id, like: all[i].id, mood: all[i].mood, x: x + (3.4 + (Double(c) + Double(row) / 2) * (BandParcel.wide + apart) + off * 0.5) * z, y: y - Double(row) * z * BandParcel.high, size: z))
                i += 1
            }
        }
    }
    /// 0 to 3, always the same for the same name.
    static func hash(_ id: String) -> Int { id.unicodeScalars.reduce(0) { $0 &* 31 &+ Int($1.value) } & 3 }
}
