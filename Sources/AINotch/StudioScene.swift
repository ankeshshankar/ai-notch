import Foundation

/// What the studio shows. The app fills this in and hands it over; it is the only way in. Places, movement, light and
/// Metal are the studio's own business (StudioEngine, StudioRenderer).
struct StudioScene: Equatable {
    struct Agent: Equatable, Identifiable {
        var id: String
        var name: String
        var status: Status
        /// What it holds in its hands while it works.
        var tool: Tool = .writes
        /// Its step in words, for the pointer and for VoiceOver.
        var step = ""
        var minutes = 0
    }
    enum Status: Equatable { case working, waiting, failed, finished, resting }
    enum Tool: Int, Equatable { case reads = 1, writes, tests, builds, looks, helpers }
    enum Production: Equatable { case fine, alert, snoozed }
    /// A release on its way: the boat in the window.
    struct Release: Equatable {
        /// 0 to 1.
        var progress: Double
        var isBad = false
    }
    /// The light outside the window, by the hour.
    enum Sky: Equatable {
        case night, dawn, day, dusk

        static func at(_ date: Date = Date()) -> Sky {
            switch Calendar.current.component(.hour, from: date) {
            case 5..<8: .dawn
            case 8..<17: .day
            case 17..<20: .dusk
            default: .night
            }
        }
    }

    /// The agents that have a place, in order; the rest are only counted.
    var agents: [Agent] = []
    /// More agents than places.
    var extra = 0
    /// Everything that waits for the owner, in order.
    var items: [StudioItem] = []
    /// The one on the board; nil is the first.
    var front: String?
    var production = Production.fine
    var release: Release?
    /// What is left of the week, 0 to 1.
    var week = 1.0
    /// What is left of the five hours; set only when it is the one to watch.
    var fiveHours: Double?
    var background = 0
    /// The top row's notice while the notch is open.
    var notice: String?
    var sky = Sky.night

    var frontItem: StudioItem? { items.first { $0.id == front } ?? items.first }
}

/// One thing that waits for the owner: what is on the board and on the counter.
struct StudioItem: Equatable, Identifiable {
    enum Body: Equatable {
        case command(String)
        case say(String)
        /// What a file loses and gets, and where it is.
        case change([Line], file: String)
        /// The steps of a plan, as it was written.
        case plan([String])
        /// A question and what can be picked; `isMany`: more than one.
        case ask(String, options: [Option], isMany: Bool)
    }
    struct Line: Equatable {
        enum Kind { case removed, added, same }
        var kind: Kind
        var text: String
    }
    struct Option: Equatable, Identifiable {
        var title: String
        var detail: String?
        var isPicked = false
        var id: String { title }
    }
    struct Action: Equatable, Identifiable {
        /// What the app does with the click; the studio only knows how the character takes it.
        var id: String
        var title: String
        var key: String?
        var isPrimary = false
        var mood = Mood.none
        /// It is there, but takes no click now.
        var isOff = false
        /// For the pointer and for VoiceOver.
        var help: String?
    }
    enum Mood: Equatable { case none, glad, sad }

    var id: String
    /// Whose it is; nil is the notch's own character (production).
    var agent: String?
    var isRed = false
    /// The short name beside the closed notch.
    var sign: String
    var name: String
    var what: String
    /// For the info mark and the pointer.
    var more: [String] = []
    var body: Body
    /// How many more this chat has after it: the sheets behind the board.
    var after = 0
    var actions: [Action]
    /// Which of its questions is on the board. Another one comes in from the side, like another item.
    var page = 0
    /// The failed tests' rack stands on the counter.
    var hasRack = false

    /// Names the words on the board.
    var card: String { page == 0 ? id : "\(id) \(page)" }
}
