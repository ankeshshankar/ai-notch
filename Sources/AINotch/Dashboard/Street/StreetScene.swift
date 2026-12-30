import Foundation

/// What the street shows, in minutes of the local day so that a clock mark falls on a whole number. Plain values: the
/// engine moves from one to the next.
struct StreetScene: Equatable {
    enum Mood { case working, waiting, failed, done, idle }
    struct Step: Equatable, Identifiable {
        var id: String, words: String
        /// What it does (1 reads, 2 writes, 3 checks, 4 runs, 5 the web, 6 agents), 0 not known, 9 it waits.
        var kind: Int
        var from: Double, to: Double?
        var isRed = false
        /// How many short steps this window stands for.
        var count = 1
        var waits: Bool { kind == 9 }
    }
    struct Request: Equatable, Identifiable {
        var id: String, words: String, from: Double, to: Double?, isBad: Bool
        var steps: [Step]
        /// All its steps, also the short ones that share a window.
        var stepCount: Int
        var waits: [Step] { steps.filter(\.waits) }
        var kind: Int { steps.last { !$0.waits }?.kind ?? 0 }
    }
    struct House: Equatable, Identifiable {
        var id: String, name: String, repository: String?
        var isFlat: Bool, mood: Mood, isOpen: Bool, isComplete: Bool
        var since: Double?, requests: [Request]
        /// The lines under its name when it is pointed at.
        var state: [String]
        var first: Double { requests.first?.from ?? since ?? 0 }
    }
    struct Release: Equatable, Identifiable {
        enum Kind { case production, dev, other }
        var id: String, name: String, words: String, from: Double, to: Double?, kind: Kind, isBad: Bool, isPaused: Bool, url: String?
    }
    struct Item: Equatable, Identifiable {
        enum Who: Equatable { case host, house(String), own(String) }
        var id: String, who: Who, isRed: Bool, isAlert: Bool, isCalm: Bool, rank: Int
    }
    struct Parcel: Equatable, Identifiable { var id: String, name: String, isLetter: Bool, isRest: Bool }
    /// A command at its house. The stray one stands for all whose house is not shown, and for what stopped with an error.
    struct Reel: Equatable, Identifiable { var id: String, house: String, name: String, isStray = false }
    /// 1 known, 0 not known now. Fog lies over what is not known.
    enum Known: Equatable { case yes, never, lost(at: Double?), off }

    var houses: [House] = [], releases: [Release] = [], items: [Item] = [], parcels: [Parcel] = [], reels: [Reel] = []
    /// How many there are of each kind on the shelf, also those without a place of their own.
    var toReview = 0, oldIssues = 0, others = 0
    func count(_ k: StreetShelf.Kind) -> Int {
        switch k {
        case .review: toReview
        case .issue: oldIssues
        case .others: others
        }
    }
    var production = Known.yes, builds = Known.yes, reviews = Known.yes, issues = Known.yes
    var isAlarm = false
    /// The chats themselves were read once.
    var isRead = true

    static func minute(_ t: Double) -> Double { (t + Double(TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: t)))) / 60 }
    static func time(_ minute: Double) -> Double {
        let t = minute * 60
        return t - Double(TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: t)))
    }
}
