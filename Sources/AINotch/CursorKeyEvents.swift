import Foundation
import NotchCore

// Cursor's usage events with the API key from Setup, for a Mac where the sign-in that Cursor saved cannot be read. It is the
// same service as the limits (`CursorLimitSource`: api2.cursor.sh and nowhere else), and the same rows as on the dashboard.
//
// Nothing is counted twice, whatever account the key is of: when it first reads, the time of the newest request in the ledger is
// kept as a floor, and only what came after it is added. Pages come newest first, so a range that could not be read to its end
// has its newest part in the ledger already. The rest of it is kept with the ledger (`CursorLedger.Run`) until it is in too.

enum CursorKeyEvents {
    /// Before Cursor had any use to report: the beginning, for a history that was never read.
    static let beginning = 1_672_531_200.0

    /// Page `page` of the events between two times, newest first. It only reads.
    static func ask(_ page: Int, from: Double, to: Double) -> Result<CursorLimitSource.Answer, LimitFailure> {
        let body: [String: Any] = ["teamId": 0, "startDate": String(Int((from * 1000).rounded(.down))), "endDate": String(Int((to * 1000).rounded(.up))), "page": page, "pageSize": CursorUsageSource.pageSize]
        guard let sent = try? JSONSerialization.data(withJSONObject: body) else { return .failure(.unreadable) }
        return CursorLimitSource.ask("GetFilteredUsageEvents", sent)
    }
    /// It waits for the answer on its thread, which must not be one of the pool's.
    static func page(_ page: Int, from: Double, to: Double) async -> Result<CursorLimitSource.Answer, LimitFailure> {
        await withCheckedContinuation { done in DispatchQueue.global(qos: .utility).async { done.resume(returning: ask(page, from: from, to: to)) } }
    }
    static func hasKey() async -> Bool {
        await withCheckedContinuation { done in DispatchQueue.global(qos: .utility).async { done.resume(returning: CursorLimitSource.hasKey) } }
    }

    /// The page in an answer. Where nothing is to be told, the service sends an empty object.
    static func parse(_ data: Data) -> CursorPage? {
        if let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], root.isEmpty { return CursorPage(events: [], rowCount: 0, oldest: nil, total: nil) }
        return CursorEvents.parse(data)
    }
}

/// One poll with the key, answer by answer.
struct CursorKeyReading: Sendable {
    /// The range as it was when the poll began, and where to go on in it; nil once it is read to its end.
    let asked: CursorLedger.Run
    private(set) var run: CursorLedger.Run?
    private(set) var found: [CursorEvent] = []
    /// A page of it was read, whether or not anything was on it.
    private(set) var hasRead = false
    /// Cursor answered a page with something unusable.
    private(set) var failed = false
    /// A page that stayed incomplete was taken as it is.
    private(set) var leftOut = false

    init(_ asked: CursorLedger.Run) {
        self.asked = asked
        run = asked
    }

    enum Step: Equatable {
        case next, end
        /// Not the page it should be: it is asked again later.
        case incomplete(String)
    }

    /// A page that stops before Cursor's own count is not the last one. The count alone is no end: it may be too low, and what
    /// is not read now is not asked for again. So the page after a full one is asked as well.
    mutating func take(_ page: CursorPage) -> Step {
        guard var at = run else { return .end }
        let size = CursorUsageSource.pageSize, through = (at.page - 1) * size + page.rowCount
        if at.page == 1, page.rowCount == 0, page.total ?? 0 == 0, at.total ?? 0 > 0 {
            // Nothing at all, for a range that had requests when it was broken off: believed only when it is said again and again.
            at.short = (at.short ?? 0) + 1
            run = at
            guard at.short! >= CursorLedger.keyTries else { return .incomplete(CursorUsageSource.shortReason) }
            (hasRead, leftOut, run) = (true, true, nil)
            return .end
        }
        // Nothing on a page after the count: the end. It may come without a count.
        if at.page > 1, page.rowCount == 0, let total = at.total, (at.page - 1) * size >= max(total, page.total ?? 0) {
            (hasRead, run) = (true, nil)
            return .end
        }
        if at.page > 1 {
            // Neither requests nor a count is an answer on the first page only: there were none.
            if page.total == nil, page.rowCount == 0 { return .incomplete(CursorUsageSource.shortReason) }
            // Fewer than before: the pages have moved, and something may be on one that was read already.
            if let total = page.total, let before = at.total, total < before { return .incomplete(CursorUsageSource.shortReason) }
            // Nothing on it is older than what was read: a page from before. (One request can have several rows of one time.)
            if let reached = at.reached, let oldest = page.oldest, let newest = page.newest, oldest >= reached, newest > reached || page.rowCount >= size { return .incomplete(CursorUsageSource.repeatedReason) }
        }
        var isEnd = page.rowCount < size
        if let total = page.total, page.rowCount < size, through < total {
            if page.rowCount > 0 { hasRead = true; found += page.events }
            at.short = (at.short ?? 0) + 1
            at.total = total
            run = at
            // Tried often enough: what there is of it counts, and the pages after it are read.
            guard page.rowCount > 0, at.short! >= CursorLedger.keyTries else { return .incomplete(CursorUsageSource.shortReason) }
            leftOut = true
            isEnd = at.page * size >= total
        } else {
            hasRead = true
            found += page.events
        }
        if isEnd || page.oldest.map({ $0 < at.cutoff }) ?? false {
            run = nil
            return .end
        }
        at.page += 1
        at.reached = [at.reached, page.oldest].compactMap { $0 }.min()
        at.total = page.total ?? at.total
        at.short = nil
        run = at
        return .next
    }

    mutating func fail() { failed = true }

    /// Whether the ledger has anything to take from it. Without a range broken off before, a first page that fails is just asked again.
    var tells: Bool { hasRead || failed && (asked.page > 1 || asked.total != nil) }
}

extension CursorLedger {
    /// How often one page may be unusable, about half an hour in all. An incomplete one then counts as it is, and for any other
    /// fault the range begins again at its first page: new requests are read on the way, and nothing of the range is given up.
    static let keyTries = 6

    /// The API key begins. Everything held here stays as it is, and only what came after the newest of it is added: that cannot
    /// be in it yet. Where nothing is held, all of the history is read.
    mutating func beginKey() {
        guard byKey != true else { return }
        byKey = true
        // What the sign-in had still to read of the time before is not read any more.
        if newestAt > 0 {
            partial = partial || !complete || (run?.page ?? 1) > 1
            floor = newestAt
        }
        failures = 0
        finishBackfill()
    }

    /// Another key: it begins at the newest request held here now. A range not read to its end is the exception, or the rest of it
    /// would be lost: it begins again at its first page, and what was read of it is known by its names. It is marked for good:
    /// if the new key is of another account, the first one's requests in that rest may never be read.
    mutating func keyChanged() {
        guard byKey == true else { return }
        failures = 0
        if let run {
            partial = true
            self.run = Run(page: 1, cutoff: run.cutoff, total: run.total)
        } else if newestAt > 0 { floor = newestAt }
    }

    /// What to ask by key: the rest of a range not read to its end, or all since the newest request.
    func keyRun(now: Double) -> Run {
        if let run, run.page > 1, run.to != nil { return run }
        return Run(page: 1, cutoff: nextRequest().cutoff ?? CursorKeyEvents.beginning, to: now, total: run?.total, short: run?.short)
    }

    /// Takes in what a poll by key read, and keeps what is left of its range.
    mutating func take(_ reading: CursorKeyReading) {
        beginKey()
        var found = reading.found
        // The rows of one request can lie on both sides of a page's border: in the middle of a range the largest still counts.
        if reading.asked.page > 1 || reading.asked.short != nil {
            found.removeAll { event in recent[event.key].map { (event.tally.cost, event.tally.output) < ($0.tally.cost, $0.tally.output) } ?? false }
        }
        merge(found, cutoff: reading.asked.cutoff)
        partial = partial || reading.leftOut
        run = reading.run
        guard let next = run else {
            failures = 0
            return pruneRecent()
        }
        if next.page != reading.asked.page { failures = 0 }
        if reading.failed { failures += 1 }
        guard failures >= Self.keyTries else { return }
        failures = 0
        run = Run(page: 1, cutoff: next.cutoff, total: next.total)
    }

    /// Since when some requests are still missing: a range was not read to its end.
    var unreadSince: Double? { byKey == true ? run.map { max($0.cutoff, floor ?? 0) } : nil }
}
