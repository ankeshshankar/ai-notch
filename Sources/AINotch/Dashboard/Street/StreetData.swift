import Foundation
import NotchCore

/// Today's snapshot as a street. Nothing is read here and nothing is decided: every value comes from the snapshot.
extension StreetScene {
    /// A gap shorter than this between two steps is part of the first one: the agent was thinking.
    static let gap = 2.0
    /// Shorter steps share a window with the next one: a window must be seen and hit.
    static let least = 1.3

    init(_ s: TodaySnapshot, now: Double, room: Int) {
        self.init()
        // In the lanes' own order: who waits for you first, then who works, then who finished.
        houses = s.lanes.filter { !$0.requests.isEmpty }.map { Self.house($0, now: now) }
        releases = s.releases.map { r in
            let words = r.words.lowercased(), isApp = words.contains("ios") || words.contains("android")
            let place: Release.Kind = words.contains("production") ? .production : words.hasPrefix("dev") || isApp && words.contains("dev") ? .dev : .other
            return Release(id: r.id, name: r.words, words: r.words, from: Self.minute(r.start), to: r.end.map(Self.minute), kind: place, isBad: r.tone == .failed, isPaused: r.tone == .waiting, url: r.url?.absoluteString)
        }
        items = s.needs.map { Self.item($0, houses: Set(houses.map(\.id))) }
        isAlarm = s.needs.contains { if case .production = $0 { true } else { false } }

        parcels = StreetShelf.things(s.toReview.map { Parcel(id: $0.id, name: $0.title, isLetter: false, isRest: false) }, s.oldIssues.map { Parcel(id: $0.id, name: $0.title, isLetter: true, isRest: false) }, room: room)
        toReview = s.toReview.count; oldIssues = s.oldIssues.count; others = s.waitingOnOthers ?? 0
        reels = s.tasks.compactMap { t in s.lanes.first { $0.name == t.chat }.map { Reel(id: t.id, house: $0.id, name: t.name) } }
        if reels.count < s.tasks.count || !s.stopped.isEmpty { reels.append(Reel(id: "stray", house: "", name: "Background tasks", isStray: true)) }
        production = Self.known(s.production.source); builds = Self.known(s.builds); reviews = Self.known(s.reviews); issues = Self.known(s.issues)
        isRead = s.hasLanes
    }

    static func known(_ s: DKSource) -> Known {
        switch s {
        case .fresh, .old: .yes
        case .reading: .never
        case .failed(_, let last): .lost(at: last.map(minute))
        case .off: .off
        }
    }

    static func item(_ n: TodayNeed, houses: Set<String>) -> Item {
        func at(_ session: String?) -> Item.Who { session.flatMap { houses.contains($0) ? .house($0) : nil } ?? .own(session ?? n.id) }
        return switch n {
        case .production: Item(id: n.id, who: .host, isRed: true, isAlert: true, isCalm: false, rank: 0)
        case .ask(let p, _, _, _, _): Item(id: n.id, who: at(p.request.session), isRed: false, isAlert: false, isCalm: false, rank: 1)
        case .chat(let session, _, _, _): Item(id: n.id, who: at(session), isRed: false, isAlert: false, isCalm: false, rank: 1)
        case .stopped(let session, _, _, _): Item(id: n.id, who: at(session), isRed: true, isAlert: false, isCalm: false, rank: 2)
        case .failure(let f): Item(id: n.id, who: at(f.stopped), isRed: true, isAlert: false, isCalm: false, rank: 3)
        case .stuck(let s): Item(id: n.id, who: at(s.session), isRed: true, isAlert: false, isCalm: false, rank: 4)
        case .reminder: Item(id: n.id, who: .host, isRed: false, isAlert: false, isCalm: true, rank: 5)
        }
    }

    // MARK: A lane is a house

    static func house(_ l: TodayLane, now: Double) -> House {
        let mood: Mood = l.tone == .waiting || l.asks > 0 ? .waiting : l.tone == .failed || l.stuck > 0 || l.quietSince != nil ? .failed : l.tone == .working ? .working : l.tone == .done ? .done : .idle
        let place = "\(l.repository ?? "") \(l.name)".lowercased()
        return House(id: l.id, name: l.name, repository: l.repository, isFlat: (l.repository ?? "").lowercased().contains("api") || place.contains("backend"), mood: mood, isOpen: l.isOpen, isComplete: l.isComplete,
                     since: l.since.map(minute), requests: l.requests.map { request($0, isStuck: mood == .failed && $0.end == nil, now: now) }, state: [])
    }

    static func kind(_ phrase: String?) -> Int {
        switch TodayStep.kind(phrase) {
        case .read, .look: 1
        case .edit: 2
        case .check: 3
        case .command, .send: 4
        case .web: 5
        case .agents: 6
        default: 0
        }
    }

    static func request(_ r: DayRequest, isStuck: Bool, now: Double) -> Request {
        let isBad = r.outcome == .failed
        return Request(id: r.id, words: r.title, from: minute(r.start), to: r.end.map(minute), isBad: isBad, steps: windows(r, isStuck: isStuck, now: now), stepCount: r.steps.count)
    }

    /// The request's time without a hole: each step lasts until the next one, each wait has a window of its own, and
    /// what is too short to see lies in one window with what followed.
    static func windows(_ r: DayRequest, isStuck: Bool, now: Double) -> [Step] {
        struct Bit {
            var id: String, words: String?, from: Double, to: Double?, kind: Int, isRed: Bool, count = 1, isWait = false
            func length(_ now: Double) -> Double { (to ?? now) - from }
        }
        let end = r.end.map(minute), clock = minute(now), start = minute(r.start), last = end ?? clock
        var bits: [Bit] = []
        for s in r.steps.sorted(by: { ($0.start, $0.id) < ($1.start, $1.id) }) {
            let from = max(minute(s.start), start)
            guard from < last || end == nil else { continue }
            // Two that ran at the same time: the later one goes on from where the first ended.
            if var before = bits.last, before.to == nil || before.to! > from { before.to = max(before.from, from); bits[bits.count - 1] = before }
            else if let before = bits.last, from - before.to! < gap { bits[bits.count - 1].to = from }
            bits.append(Bit(id: s.id, words: s.phrase, from: from, to: s.end.map { min(minute($0), last) }, kind: kind(s.phrase), isRed: s.outcome == .failed))
        }
        if bits.isEmpty { bits = [Bit(id: r.id + ":all", words: r.title, from: start, to: end, kind: 0, isRed: r.outcome == .failed)] }
        if bits[0].from - start < gap { bits[0].from = start }
        let n = bits.count - 1
        if let end { if bits[n].to == nil || end - bits[n].to! < gap { bits[n].to = end } } else { bits[n].to = nil }

        // A wait cuts the step it came in.
        for w in r.waits.sorted(by: { $0.start < $1.start }) {
            let a = max(start, minute(w.start)), b = w.end.map { min(minute($0), last) }
            guard b == nil ? end == nil : b! - a > 0.05 else { continue }
            var next: [Bit] = []
            for bit in bits {
                let to = bit.to ?? .infinity, until = b ?? .infinity
                if to <= a || bit.from >= until { next.append(bit); continue }
                if bit.isWait { next.append(bit); continue }
                if bit.from < a - 0.02 { var x = bit; x.to = a; next.append(x) }
                if to > until + 0.02 { var x = bit; x.from = until; x.id = bit.from < a - 0.02 ? bit.id + ":2" : bit.id; next.append(x) }
            }
            next.append(Bit(id: r.id + ":wait:\(Int(w.start))", words: b == nil ? "Waiting for you" : "Waited for you", from: a, to: b, kind: 9, isRed: b == nil && isStuck, isWait: true))
            bits = next.sorted { ($0.from, $0.id) < ($1.from, $1.id) }
        }

        // Short ones join the one after; the open one is always a window of its own.
        var out: [Bit] = [], group: Bit?, longest = 0.0
        func close() { if let g = group { out.append(g) }; group = nil }
        for bit in bits {
            if bit.isWait || bit.to == nil {
                if var g = group {
                    // What is left before it is too short: it goes to the window before.
                    if g.length(clock) < least, let before = out.last, !before.isWait, before.to == g.from { out[out.count - 1].to = g.to; out[out.count - 1].count += g.count; group = nil } else { g.to = min(g.to ?? bit.from, bit.from); group = g; close() }
                }
                out.append(bit)
                continue
            }
            if var g = group {
                let long = bit.length(clock)
                if bit.from - (g.to ?? bit.from) > 0.02 { close(); group = bit; longest = long } else {
                    g.to = bit.to; g.count += 1; g.isRed = g.isRed || bit.isRed
                    if long > longest { g.words = bit.words; g.kind = bit.kind; longest = long }
                    group = g
                }
            } else { group = bit; longest = bit.length(clock) }
            if group!.length(clock) >= least { close() }
        }
        if let g = group {
            if let before = out.last, !before.isWait, before.to == g.from { out[out.count - 1].to = g.to; out[out.count - 1].count += g.count; out[out.count - 1].isRed = before.isRed || g.isRed; group = nil } else { close() }
        }
        if r.outcome == .failed, let i = out.indices.last(where: { !out[$0].isWait }) { out[i].isRed = true }
        return out.map { Step(id: $0.id, words: $0.words ?? "Work without a name", kind: $0.kind, from: $0.from, to: $0.to, isRed: $0.isRed, count: $0.count) }
    }
}
