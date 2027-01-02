import Foundation
import NotchCore

// Part of `--cursor-usage-selfcheck`: reading by API key (`CursorKeyEvents`), against a made-up service in memory. The point is a
// long reading that breaks off again and again while new requests come in: in the end every request is there, and once.
enum CursorKeySelfCheck {
    private static let start = 1_800_000_000.0, size = CursorUsageSource.pageSize

    private static func event(_ id: String, _ time: Double, _ n: Int = 10) -> CursorEvent {
        var tally = TokenTally()
        tally.input = n
        tally.output = n
        tally.cost = Double(n) / 100
        return CursorEvent(key: "\(id)\u{0}m\u{0}\(Int(time * 1000))", time: time, model: "m", tally: tally)
    }

    /// How often a request was given up that Cursor kept back.
    nonisolated(unsafe) private static var givenUp = 0
    private enum Fault: CaseIterable { case offline, error, empty, short, again, shrunk }

    /// What the service tells of `rows` (newest first) for one page of a range. `less`: its count is that many too low.
    private static func answer(_ rows: [CursorEvent], _ run: CursorLedger.Run, _ fault: Fault? = nil, less: Int = 0) -> CursorPage {
        let listed = rows.filter { $0.time >= run.cutoff && $0.time <= run.to ?? .infinity }
        if listed.isEmpty || fault == .empty { return CursorPage(events: [], rowCount: 0, oldest: nil, total: nil) }
        let first = (max(run.page - (fault == .again ? 1 : 0), 1) - 1) * size
        var shown = Array(listed.dropFirst(first).prefix(size))
        if fault == .short, !shown.isEmpty { shown.remove(at: shown.count / 2) }
        return CursorPage(events: shown, rowCount: shown.count, oldest: shown.map(\.time).min(), total: max(listed.count - less - (fault == .shrunk ? size : 0), 0), newest: shown.map(\.time).max())
    }

    /// One poll, as the app does it: up to `pages` pages, each with its fault or none. What it says stopped it, if anything did.
    @discardableResult
    private static func poll(_ ledger: inout CursorLedger, _ rows: [CursorEvent], now: Double, pages: Int = 40, less: Int = 0, _ fault: (Int) -> Fault? = { _ in nil }) -> String? {
        var held = ledger
        held.beginKey()
        var reading = CursorKeyReading(held.keyRun(now: now)), stopped: String?
        for _ in 0..<pages {
            guard let run = reading.run, stopped == nil else { break }
            let wrong = fault(run.page)
            if wrong == .offline { stopped = "offline"; break }
            if wrong == .error { reading.fail(); stopped = "error"; break }
            if case .incomplete(let why) = reading.take(answer(rows, run, wrong, less: less)) { reading.fail(); stopped = why }
        }
        if reading.tells { ledger.take(reading) }
        givenUp += reading.leftOut ? 1 : 0
        return stopped
    }

    /// What is held once the requests up to `start` were read with the sign-in.
    private static func held(_ rows: [CursorEvent]) -> CursorLedger {
        var ledger = CursorLedger()
        ledger.merge(rows, cutoff: nil)
        ledger.finishBackfill()
        return ledger
    }

    static func run(_ check: (String, Bool) -> Void) {
        let old = (0..<90).map { event("old\($0)", start - Double($0) * 600) }
        let fresh = (0..<230).map { event("new\($0)", start + Double(230 - $0) * 900) }
        let now = start + 300 * 900
        func whole(_ ledger: CursorLedger, _ count: Int) -> Bool { ledger.events == count && ledger.total.input == 10 * count && ledger.run == nil && !ledger.partial }

        var ledger = held(old)
        let days = ledger.byDay
        poll(&ledger, fresh + old, now: now)
        check("key: what came after the newest request is added, and once", whole(ledger, 320) && ledger.floor == start && ledger.byKey == true)
        poll(&ledger, fresh + old, now: now + 60)
        check("key: a second poll adds nothing", whole(ledger, 320))
        ledger = held(old)
        poll(&ledger, [event("after", start + 0.001), event("at", start), event("before", start - 0.001)], now: now)
        check("key: of another account only what came strictly after the newest request", whole(ledger, 91) && ledger.total.input == 910 && days.keys.allSatisfy { ledger.byDay[$0] != nil })
        ledger = CursorLedger()
        poll(&ledger, fresh + old, now: now)
        check("key: an empty ledger has no floor, and all is read", whole(ledger, 320) && ledger.floor == nil && ledger.complete)
        ledger = CursorLedger()
        poll(&ledger, [], now: now)
        check("key: no use at all is an answer", ledger.events == 0 && ledger.run == nil && ledger.byKey == true && !ledger.partial)
        ledger = held(old)
        check("key: no connection at the first page leaves the ledger as it was", poll(&ledger, fresh + old, now: now) { _ in .offline } == "offline" && ledger == held(old))

        // A page that is not what it should be, and the good poll after it.
        for (fault, name) in [(Fault.empty, "an empty answer"), (.short, "a request missing"), (.again, "the page before again"), (.shrunk, "a smaller count than before"), (.error, "an error")] {
            ledger = held(old)
            let why = poll(&ledger, fresh + old, now: now) { $0 == 3 ? fault : nil }
            check("key: \(name) on page 3 is not the end", why != nil && ledger.run?.page == 3 && !whole(ledger, 320) && ledger.unreadSince == start)
            poll(&ledger, fresh + old, now: now + 60)
            check("key:   the next good poll completes it", whole(ledger, 320) && ledger.unreadSince == nil)
        }
        for less in [6, 31, 131, 230] {
            ledger = held(old)
            poll(&ledger, fresh + old, now: now, less: less)
            check("key: Cursor's count is \(less) too low for 231 requests: all of them are read", whole(ledger, 320))
            ledger = held(old)
            poll(&ledger, fresh + old, now: now, less: less) { $0 == 4 ? .offline : nil }
            poll(&ledger, fresh + old, now: now + 60, less: less)
            check("key:   also when it breaks off on the way", whole(ledger, 320))
        }
        for (fault, name) in [(nil, "a count without requests"), (Fault.empty, "an empty answer")] {
            ledger = held(old)
            poll(&ledger, Array(fresh.suffix(99)) + old, now: now) { $0 == 3 ? fault : nil }
            check("key: two full pages, and \(name) after them: the end", whole(ledger, 189))
        }
        ledger = held(old)
        for _ in 0..<CursorLedger.keyTries { poll(&ledger, fresh + old, now: now) { $0 == 2 ? .short : nil } }
        check("key: a request that never comes: the pages after it are read, and it is marked", ledger.events == 319 && ledger.run == nil && ledger.partial)
        ledger = held(old)
        for k in 0..<CursorLedger.keyTries { poll(&ledger, [event("extra\(k)", now + Double(k))] + fresh + old, now: now + Double(k)) { $0 == 3 ? .error : nil } }
        check("key: a page that always fails: the range begins again at its first page, and nothing is given up", ledger.run?.page == 1 && ledger.run?.cutoff == start && !ledger.partial)
        poll(&ledger, [event("extra", now + 50)] + fresh + old, now: now + 60)
        check("key:   then it is read to its end, with what came meanwhile", whole(ledger, 322))

        // The key is changed.
        ledger = held(old)
        poll(&ledger, fresh + old, now: now)
        ledger.keyChanged()
        poll(&ledger, [event("theirs", now + 1)] + (0..<80).map { event("theirs\($0)", start + 230 * 900 - Double($0) * 1000) }, now: now + 60)
        check("key: changed to another account: only what came after the newest request held then", whole(ledger, 321) && ledger.floor == start + 230 * 900)
        ledger = held(old)
        poll(&ledger, fresh + old, now: now) { $0 == 3 ? .offline : nil }
        ledger.keyChanged()
        poll(&ledger, fresh + old, now: now + 60)
        check("key: a new one of the same account in the middle of a range: the rest of it is not lost, and it is marked", ledger.events == 320 && ledger.total.input == 3200 && ledger.run == nil && ledger.partial)
        ledger = held(old)
        poll(&ledger, fresh + old, now: now) { $0 == 3 ? .offline : nil }
        ledger.keyChanged()
        poll(&ledger, (0..<80).map { event("theirs\($0)", start + 230 * 900 - Double($0) * 1000) }, now: now + 60)
        ledger.keyChanged()
        poll(&ledger, fresh + old, now: now + 120)
        check("key: of another account then, and the first again: the first one's rest is missing, and it says so", ledger.run == nil && ledger.events == 90 + 100 + 80 && ledger.partial)

        ledger = held(old)
        poll(&ledger, fresh + old, now: now) { $0 == 3 ? .offline : nil }
        ledger.keyChanged()
        check("key:   nor when Cursor then says that there is nothing at all", poll(&ledger, fresh + old, now: now + 60) { _ in .empty } != nil && ledger.run != nil)
        poll(&ledger, fresh + old, now: now + 120)
        check("key:   the next good poll completes it", ledger.events == 320 && ledger.total.input == 3200 && ledger.run == nil)
        ledger = held(old)
        poll(&ledger, fresh + old, now: now) { $0 == 3 ? .offline : nil }
        ledger.keyChanged()
        for _ in 0..<CursorLedger.keyTries { poll(&ledger, [], now: now + 60) }
        check("key: changed in the middle of a range to an account without any use: that is believed in the end, and marked", ledger.run == nil && ledger.partial && ledger.events == 190)

        // One request with several rows, on both sides of a page's border and of a break.
        for larger in [0, 1] {
            var rows = (0..<120).map { event("r\($0)", start + Double(200 - $0) * 60) }
            let time = rows[49].time
            rows[49] = event("twice", time, larger == 0 ? 30 : 10)
            rows[50] = event("twice", time, larger == 1 ? 30 : 10)
            ledger = held(old)
            poll(&ledger, rows + old, now: now) { $0 == 2 ? .offline : nil }
            poll(&ledger, rows + old, now: now + 60)
            check("key: the rows of one request on both sides of a break: the largest counts", ledger.events == 90 + 119 && ledger.total.input == 900 + 1180 + 30 && ledger.run == nil)
        }

        // Everything at once, many times over.
        var wrong = [UInt64](), breaks = 0, left = 0
        for seed in 1...400 as ClosedRange<UInt64> {
            let (ok, stops, isPartial) = storm(seed)
            if !ok { wrong.append(seed) }
            breaks += stops
            left += isPartial ? 1 : 0
        }
        check("key: 400 long readings with \(breaks) breaks at any page, restarts, new requests and new keys: each ends complete, nothing twice (\(left) marked: a request Cursor kept back, or a new key on the way)\(wrong.isEmpty ? "" : ", wrong: \(wrong.prefix(5))")", wrong.isEmpty && breaks > 2000)
    }

    /// The same numbers for the same seed.
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private static func storm(_ seed: UInt64) -> (ok: Bool, breaks: Int, isPartial: Bool) {
        var dice = Dice(state: seed), now = start + 1000, breaks = 0, number = 0, isMarked = false, before = givenUp
        // For some the count is too low all the time. Then an end that comes too early does not show, so they have none.
        let less = Int.random(in: 0..<4, using: &dice) == 0 ? Int.random(in: 1...120, using: &dice) : 0
        let old = (0..<Int.random(in: 0...70, using: &dice)).map { event("old\($0)", start - Double($0) * 100) }
        var rows = old
        /// Requests up to now, some of them with two rows.
        func use(_ count: Int, since: Double) {
            for _ in 0..<count {
                number += 1
                let time = (Double.random(in: since...now, using: &dice) * 1000).rounded() / 1000, sizes = Int.random(in: 0..<6, using: &dice) == 0 ? [20, 10] : [10]
                guard time > since else { continue }
                rows += sizes.shuffled(using: &dice).map { event("n\(number)", time, $0) }
            }
            rows = rows.enumerated().sorted { ($0.element.time, $1.offset) > ($1.element.time, $0.offset) }.map(\.element)
        }
        now += 400_000
        use(Int.random(in: 0...420, using: &dice), since: start)
        var ledger = held(old), saved = ledger
        for _ in 0..<Int.random(in: 1...25, using: &dice) {
            let risk = Int.random(in: 2...8, using: &dice), pages = Int.random(in: 1...6, using: &dice)
            var draw = dice
            if poll(&ledger, rows, now: now, pages: pages, less: less, { page in
                // The first page's count has nothing to be held against.
                Int.random(in: 0..<risk, using: &draw) == 0 ? Fault.allCases.filter { ($0 != .shrunk || page > 1) && (less == 0 || $0 != .empty && $0 != .short) }.randomElement(using: &draw) : nil
            }) != nil { breaks += 1 }
            dice = draw
            switch Int.random(in: 0..<8, using: &dice) {
            case 0: ledger = saved; breaks += 1     // Killed: what was not written is gone.
            case 1:
                isMarked = isMarked || ledger.run != nil
                ledger.keyChanged()
                saved = ledger
            case 2...4: saved = (try? JSONEncoder().encode(ledger)).flatMap { try? JSONDecoder().decode(CursorLedger.self, from: $0) } ?? CursorLedger()
            default: break
            }
            let then = now
            now += Double.random(in: 60...9000, using: &dice)
            if Bool.random(using: &dice) { use(Int.random(in: 0...60, using: &dice), since: then) }
        }
        for _ in 0..<4 { poll(&ledger, rows, now: now, less: less); now += 60 }
        var best: [String: Int] = [:]
        for row in rows { best[row.key] = max(best[row.key] ?? 0, row.tally.input) }
        let isWhole = ledger.events == best.count && ledger.total.input == best.values.reduce(0, +)
        let isPart = givenUp > before && ledger.partial && ledger.events <= best.count && ledger.total.input <= best.values.reduce(0, +) && ledger.events >= best.count - 3
        return (ledger.run == nil && (isWhole && (!ledger.partial || isMarked) || isPart) && (ledger.partial || !isMarked), breaks, ledger.partial)
    }
}
