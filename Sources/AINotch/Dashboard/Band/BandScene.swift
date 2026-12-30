import Foundation

/// The picture over the lists of Agents and Pull requests: a piece of the quay, seen from nearer than on Today. Its things
/// are the page's own items, in the order of the list under it. Plain values in the picture's own points: the page says
/// what there is and where, the engine takes everything there.
struct BandScene: Equatable {
    /// waiting: for you. paused: at work, and told to wait. idle: nothing goes on.
    enum Mood: Equatable { case waiting, failed, working, paused, done, idle }

    /// An agent. `work`: what it has in its hands (`StreetAct.works`). Upstairs is a window for each helper.
    struct House: Equatable, Identifiable {
        var id: String, mood: Mood, isFlat = false, work = 2, kids: [Mood] = []
        /// Nobody lives here: a shed on the quay, with parcels before its door.
        var isShed = false
        /// Whose colour and face it has, when that is not its own id.
        var like = ""
        var x: Double, width: Double, isMatch = true
    }
    /// A pull request. (x, y) is the middle of its foot; `like` gives its colour.
    struct Parcel: Equatable, Identifiable {
        var id: String, like: String, mood: Mood
        var x: Double, y: Double, size: Double, isMatch = true
    }
    var houses: [House] = [], parcels: [Parcel] = []
    /// The app's own mascot with a lantern, beside what waits for you.
    var host: Double?
    /// It has no lantern and nothing to tell: it smiles.
    var isHostGlad = false
    /// Not read now: fog lies over it.
    var isFog = false

    static let empty = BandScene()
}

/// The sizes of the big window and of the small one. All heights are from the picture's top, which is `DK.bar` under the
/// window's.
struct BandSize: Equatable {
    var width = 1440.0, isBig = true
    /// Where the planks begin, and where the flat ground does.
    var quay: Double, foot: Double
    /// The window's height, for a sky without a seam under the bar.
    var window = 900.0
    /// How much lower the upper floor is, where words stand right over the roofs.
    var trim = 0.0

    var height: Double { foot + 2 }
    var water: Double { quay - (isBig ? 52 : 38) }
    /// The ground floor, the floor over it, one of the crew inside and in front of its door.
    var ground: Double { isBig ? 76 : 54 }
    var storey: Double { (isBig ? 44 : 21) - trim }
    var inside: Double { isBig ? 2.6 : 1.95 }
    var front: Double { isBig ? 4.6 : 3.2 }
    var bench: Double { isBig ? 10 : 8.5 }
    /// How deep the planks are before the front of the quay.
    var lip: Double { isBig ? 11 : 9 }
    var gap: Double { isBig ? 14 : 9 }
    var widest: Double { isBig ? 158 : 104 }
}
