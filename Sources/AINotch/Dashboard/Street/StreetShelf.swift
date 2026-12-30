import Foundation

/// The right end of the counter: what you have to review, old issues, and what waits on others.
/// With room every thing has its name under it. Without, one line for each kind says how many there are.
struct StreetShelf: Equatable {
    enum Kind: String, CaseIterable {
        case review, issue, others
        func words(_ n: Int) -> String {
            switch self {
            case .review: "\(n) to review"
            case .issue: "\(n) old issue\(n == 1 ? "" : "s")"
            case .others: "\(n) wait\(n == 1 ? "s" : "") on others"
            }
        }
    }
    let isNamed: Bool
    /// How many things have a place beside the two at the counter.
    let room: Int
    /// From thing to thing, from the last one to the pile, from the pile to the window's edge, and their size beside the full one.
    let step: Double, gap: Double, pile: Double, scale: Double
    /// Where the first line begins under the counter's edge, from line to line, and how far they reach to the right of the pile's middle.
    let top: Double, pitch: Double, reach: Double

    init(width: Double) {
        let isBig = width >= DashShellSize.big, s = isBig ? StreetSizes.big : .small, free = width - s.place[1] - s.pw
        func places(after first: Double, step: Double, gap: Double, pile: Double) -> Int { 1 + Int(((free - first - gap - pile) / step).rounded(.down)) }
        let named = isBig ? places(after: 48, step: 96, gap: 84, pile: 44) : 0
        isNamed = named > 2
        if named > 2 {
            room = named
            (step, gap, pile, scale, top, pitch, reach) = (96, 84, 44, 1, 19, 0, 0)
        } else if isBig {
            room = max(2, places(after: 24, step: 38, gap: 44, pile: 34))
            (step, gap, pile, scale, top, pitch, reach) = (38, 44, 34, 0.83, 17, 18, 16)
        } else {
            room = max(2, places(after: 20, step: 36, gap: 38, pile: 26))
            (step, gap, pile, scale, top, pitch, reach) = (36, 38, 26, 1, 10, 15.5, 14)
        }
    }

    /// Reviews and old issues side by side. Each kind keeps a place of its own, and its last one stands for those that do not fit.
    static func things(_ reviews: [StreetScene.Parcel], _ issues: [StreetScene.Parcel], room: Int) -> [StreetScene.Parcel] {
        func kept(_ all: [StreetScene.Parcel], _ places: Int, isLetter: Bool) -> [StreetScene.Parcel] {
            guard all.count > places else { return all }
            let n = all.count - max(0, places - 1), more = n < all.count ? "\(n) more" : "\(n)"
            return Array(all.prefix(max(0, places - 1))) + [StreetScene.Parcel(id: isLetter ? "rest issues" : "rest", name: isLetter ? "\(more) old issue\(n == 1 ? "" : "s")" : "\(more) to review", isLetter: isLetter, isRest: true)]
        }
        let letters = issues.isEmpty ? 0 : min(issues.count, max(1, room - reviews.count))
        return kept(reviews, max(reviews.isEmpty ? 0 : 1, room - letters), isLetter: false) + kept(issues, letters, isLetter: true)
    }
}

/// How many there are of one kind, in words.
@MainActor final class StreetLine {
    let kind: StreetShelf.Kind
    /// The last number that was not zero: it stays while the line fades.
    var count = 0
    var al = Spring(0, 0.3, 1), row = Spring(0, 0.42, 0.92), dim = 1.0
    init(_ kind: StreetShelf.Kind) { self.kind = kind }
}
