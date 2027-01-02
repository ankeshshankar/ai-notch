import DashCore
import Foundation

// Where everything on the Releases page is, and what stands in its picture. All plain values: no drawing and no reading.
// The picture is the way out: at the left the parcels that wait on the quay, one for each change, then the houses of Dev
// and Stage, and at last the lighthouse, which is Production. Places are points from the page's upper left corner.

/// One thing that can be opened at the right: a step, a change, or a part of a place.
enum ReleasesPick: Hashable {
    case step(String), change(String), part(ReleasesPlace, String)
    var isChange: Bool { if case .change = self { true } else { false } }
}

struct ReleasesPlan: Equatable {
    let width: Double, height: Double
    let isBig: Bool
    /// The quay's edge: parcels and houses stand on it. Under it the headings, then the ground with the lists.
    let quay: Double

    init(width: Double, height: Double) {
        self.width = max(width, 1)
        self.height = max(height, 1)
        isBig = width >= DashShellSize.big
        // As on Issues: more height goes to the sky first, and a low window takes some of it back.
        let window = height + DK.bar, usual = isBig ? 900.0 : 620
        let extra = window > usual ? min(80, window - usual) : isBig ? -min(60, (usual - window) * 0.4) : 0
        quay = (isBig ? 418 : 280) + extra - DK.bar
    }
    func pick(_ big: Double, _ small: Double) -> Double { isBig ? big : small }

    var pad: Double { pick(44, 22) }
    var gap: Double { pick(40, 22) }
    var strip: Double { pick(40, 30) }
    var ground: Double { quay + strip }
    var listsHigh: Double { max(0, height - ground) }

    // The three columns: what is in it, the steps, and what is opened with today's deploys under it.
    private var side: Double { pick(404, 300) * min(max(width / pick(1440, 980), pick(0.86, 1)), 1.25) }
    private var column: Double { (width - 2 * pad - 2 * gap - side) / 2 }
    func left(_ i: Int) -> Double { pad + Double(i) * (column + gap) }
    func wide(_ i: Int) -> Double { i == 2 ? side : column }

    // The places. Each has a third of what is right of the parcels: the house, and its parts' names beside it. In a small
    // window they begin further left than the column under them, so that a part and its commit have one line.
    private var placesLeft: Double { left(1) - pick(0, 28) }
    private var block: Double { (width - pad - placesLeft) / 3 }
    var houseWide: Double { pick(100, 52) }
    var half: Double { pick(26, 19) }
    /// The middle of the house, or of the lighthouse.
    func middle(_ i: Int) -> Double { placesLeft + Double(i) * block + (i == 2 ? half + pick(18, 8) : houseWide / 2) }
    func labelLeft(_ i: Int) -> Double { middle(i) + (i == 2 ? half : houseWide / 2) + pick(14, 8) }
    func labelWide(_ i: Int) -> Double { (i == 2 ? width - pad : placesLeft + Double(i + 1) * block - pick(16, 6)) - labelLeft(i) }
    /// The place's name on the strip; Production's is beside the light its lamp has on the water.
    func headLeft(_ i: Int) -> Double { i == 2 ? labelLeft(2) : middle(i) - houseWide / 2 }
    func headWide(_ i: Int) -> Double { (i == 2 ? width - pad : i == 1 ? quayEnd - pick(10, 6) : middle(1) - houseWide / 2 - pick(16, 8)) - headLeft(i) }
    var quayEnd: Double { placesLeft + 2 * block - pick(6, 3) }

    // Three storeys: Backend, iPhone app, Android app.
    /// The end of the sea, between two storeys: so it never runs through a name.
    var horizon: Double { quay - storey - pick(1, 2) }
    var storey: Double { pick(62, 43) }
    var lampY: Double { quay - pick(268, 172) }
    var eaves: Double { quay - 3 * storey - pick(12, 6) }
    var roof: Double { pick(26, 13) }
    func floorY(_ row: Int) -> Double { quay - storey * (2.5 - Double(row)) - pick(5, 2) }
    struct Box: Equatable, Hashable { var x: Double, y: Double, wide: Double, high: Double }
    /// The glass of a part's window.
    func window(_ place: Int, _ row: Int) -> Box {
        let y = floorY(row), high = place == 2 ? pick(34, 23) : pick(42, 29)
        let wide = place == 2 ? 1.12 * StreetPicture.shaft(at: y, lampY: lampY, foot: quay + 4, half: half) : houseWide - pick(30, 18)
        return Box(x: middle(place) - wide / 2, y: y - high / 2, wide: wide, high: high)
    }
    /// All the room a part has: window and name.
    func spot(_ place: Int, _ row: Int) -> Box {
        let left = middle(place) - (place == 2 ? half : houseWide / 2)
        return Box(x: left, y: floorY(row) - storey / 2, wide: labelLeft(place) + labelWide(place) - left, high: storey)
    }

    // The parcels.
    var parcel: Double { pick(4, 2.75) }
    var slot: Double { pick(38, 26) }
    var layer: Double { pick(27, 18.5) }
    /// Where their room ends.
    var parcelsEnd: Double { placesLeft - pick(22, 12) }

    /// One parcel for each change, in the list's order: the kinds apart, on each other when there are many, and at last a number.
    func parcels(_ changes: [ReleasesChange]) -> (all: [ReleasesParcel], more: Int) {
        let kinds = ReleasesChange.Kind.allCases.map { k in changes.filter { $0.kind == k } }.filter { !$0.isEmpty }
        guard !kinds.isEmpty else { return ([], 0) }
        let apart = pick(16, 9), room = parcelsEnd - pad - Double(kinds.count - 1) * apart
        func columns(_ layers: Int) -> [Int] { kinds.map { ($0.count + layers - 1) / layers } }
        var layers = 1
        while layers < 3, Double(columns(layers).reduce(0, +)) * slot > room { layers += 1 }
        var wide = columns(layers)
        // Too many even so: the widest pile gives way until the rest, and the number, have room.
        while wide.contains(where: { $0 > 1 }), Double(wide.reduce(0, +)) * slot > room - (wide == columns(layers) ? 0 : slot) { wide[wide.firstIndex(of: wide.max()!)!] -= 1 }
        var out: [ReleasesParcel] = [], x = pad
        for (own, n) in zip(kinds, wide) {
            // One that failed is never only in the number.
            let bad = own.filter(\.hasFailed), fine = own.filter { !$0.hasFailed }.prefix(max(0, n * layers - bad.count)), stand = Set((bad + fine).map(\.id))
            for (i, c) in own.filter({ stand.contains($0.id) }).prefix(n * layers).enumerated() {
                let up = i / n, shift = Double((Int(c.id.utf8.last ?? 0) * 5 + i * 3) % 5 - 2) * (up == 0 ? 0.4 : 0.9)
                out.append(ReleasesParcel(id: c.id, x: x + slot * (Double(i % n) + 0.5) + shift, y: quay + pick(3, 2) - Double(up) * layer, isBad: c.hasFailed))
            }
            x += Double(n) * slot + apart
        }
        return (out, changes.count - out.count)
    }
}

struct ReleasesParcel: Hashable, Identifiable { var id: String, x: Double, y: Double, isBad: Bool }

/// How a part of a place looks in its window.
struct ReleasesLight: Hashable {
    enum Lamp: Hashable { case off, warm, amber, red }
    var lamp = Lamp.off
    /// Something has arrived there: a parcel stands in the window.
    var isThere = false
    /// Not known, or not read lately: 0 to 1.
    var fog = 0.0
}

/// The lamp of the lighthouse: the app's health, as the page's sentence says it.
enum ReleasesHealth: Hashable {
    case well, look, bad, unknown
    /// The sentence is the only place that has it. Nothing said is not known, never well.
    init(_ detail: String) {
        self = detail.contains("The app has problems.") ? .bad : detail.contains("The app's health needs a look.") ? .look : detail.contains("healthy.") ? .well : .unknown
    }
}

extension ReleasesStep {
    /// Its state where there is little room; the whole of it is at the right when it is opened.
    var short: String { state == foot && state.hasPrefix("For the next") ? "Next release" : state }
    /// What it is about; for one that failed and has no button, where to look.
    var note: String { tone == .failed && button == nil ? foot ?? help : help }
    /// What went wrong, in words that stand alone: "Android build failed 15 min ago". Nil: it did not fail.
    var failure: String? {
        guard tone == .failed else { return nil }
        if detail.hasPrefix("Failed") { return title + " f" + detail.dropFirst() }
        return id == "builds" ? detail.replacingOccurrences(of: " failed ", with: " build failed ") : detail
    }
}

extension ReleasesSnapshot {
    /// The red line of the headline. The title counts steps and never says that one of them failed. Nil: none did.
    var failure: String? {
        let all = steps.compactMap(\.failure)
        return all.first.map { all.count == 1 ? $0 : "\($0), \(all.count - 1) more failed" }
    }

    static let nothingSent = "Nothing sent yet"
    var health: ReleasesHealth { ReleasesHealth(detail) }

    func light(_ row: ReleasesRow) -> ReleasesLight {
        let source = row.name == "Backend" ? runsSource : appSource
        let lamp: ReleasesLight.Lamp = switch row.tone { case .working: .warm; case .waiting: .amber; case .failed: .red; default: .off }
        let isUnknown = row.version == nil && row.tone == .idle && row.detail != Self.nothingSent
        return ReleasesLight(lamp: lamp, isThere: row.version != nil, fog: isUnknown ? 1 : source.isFresh ? 0 : 0.8)
    }
    func part(_ place: ReleasesPlace, _ name: String) -> ReleasesRow? { panels.first { $0.place == place }?.rows.first { $0.name == name } }

    /// What a step is about in the picture.
    func parts(of step: String) -> [ReleasesPick] {
        if let place = ReleasesPlace(rawValue: String(step.dropFirst("deploy-".count))), step.hasPrefix("deploy-") { return [.part(place, "Backend")] }
        guard step == "builds" || step == "uploads" else { return [] }
        return (panels.first { $0.place == .production }?.rows ?? []).filter { $0.name != "Backend" }.map { .part(.production, $0.name) }
    }

    /// The changes a search finds, as the list has them: kind after kind.
    func changes(_ query: String) -> [ReleasesChange] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let all = q.isEmpty ? changes : changes.filter { $0.full.localizedCaseInsensitiveContains(q) || $0.title.localizedCaseInsensitiveContains(q) || $0.source.localizedCaseInsensitiveContains(q) }
        return ReleasesChange.Kind.allCases.flatMap { k in all.filter { $0.kind == k } }
    }
    func today(_ query: String) -> [ReleasesToday] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? today : today.filter { "\($0.place) \($0.what)".localizedCaseInsensitiveContains(q) }
    }
}

/// What the right side says about the thing that is opened.
struct ReleasesOpened: Hashable {
    var over = "", title = "", line = ""
    /// The words over it say that it failed.
    var isOverBad = false
    /// The part of the line that says something failed.
    var bad: String?
    var tone = DKTone.idle
    var note = ""
    var fraction: Double?
    var button: String?, url: URL?, link = LinkSource.bitbucket
    /// The one thing to do now.
    var isMain = false

    init?(_ pick: ReleasesPick, in s: ReleasesSnapshot, isFirst: Bool) {
        switch pick {
        case .step(let id):
            guard let step = s.steps.first(where: { $0.id == id }) else { return nil }
            over = step.state; isOverBad = step.tone == .failed; title = step.title; line = step.detail + step.more; bad = step.bad; tone = step.tone; note = step.note
            if let b = step.button, let u = step.url { button = b; url = u; link = step.link; isMain = isFirst && (tone == .failed || tone == .waiting) }
        case .part(let place, let name):
            guard let row = s.part(place, name) else { return nil }
            over = "\(place.title), \(place.who.prefix(1).lowercased() + place.who.dropFirst())"
            title = [name, row.version].compactMap(\.self).joined(separator: " "); line = row.detail; bad = row.tone == .failed ? row.detail : nil
            tone = row.tone; note = row.help; fraction = row.fraction
            if let u = row.url { button = "Open in browser"; url = u; link = row.link }
        case .change(let id):
            guard let c = s.changes.first(where: { $0.id == id }) else { return nil }
            over = c.kind.title; title = c.full; line = ReleasesWords.line(c); bad = c.hasFailed ? "pipeline failed" : nil; tone = c.hasFailed ? .failed : .done
            if let u = c.url { button = c.hasFailed ? "Open the log" : "Open"; url = u }
        }
    }
}
