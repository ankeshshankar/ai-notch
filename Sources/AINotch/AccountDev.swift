import Foundation
import NotchCore

/// `AINotch --limits-check [claude|codex|cursor[=<folder>]|wait]…`: asks the tools for their limits once, as the app does, and
/// prints the numbers; at `wait` it stops until a line comes in. Never the app: nothing is saved, and no e-mail or id is printed, only whether there is one.
/// `--codex-hooks-check` asks Codex about the app's hooks.
enum AccountDev {
    static func runIfAsked(_ args: [String]) {
        if args.contains("--codex-hooks-check") {
            switch CodexProbe.trust() {
            case .connected: print("connected")
            case .waiting(let n, let all): print("waiting for approval: \(n) of \(all)")
            case .notConnected: print("not connected")
            case .couldNotAsk: print("could not ask")
            }
            exit(0)
        }
        if let index = args.firstIndex(of: "--cursor-events-check") { exit(compareCursor(Array(args[(index + 1)...]))) }
        guard let index = args.firstIndex(of: "--limits-check") else { return }
        setlinebuf(stdout)
        var accounts = args[(index + 1)...].compactMap { word -> AIAccount? in
            if word == "wait" { return AIAccount(id: word, tool: .claude) }
            let parts = word.split(separator: "=", maxSplits: 1).map(String.init)
            return AccountTool(rawValue: parts[0]).map { AIAccount(id: word, tool: $0, folder: parts.count > 1 ? parts[1] : nil) }
        }
        if accounts.isEmpty { accounts = [.standard(.claude), .standard(.codex), .standard(.cursor)] }
        for account in accounts {
            if account.id == "wait" { _ = readLine(); continue }
            let started = Date()
            let answer = LimitProbe.read(account)
            let took = String(format: "%.1f s", Date().timeIntervalSince(started))
            switch answer {
            case .failure(let failure): print("\(account.id): \(failure.rawValue), \"\(failure.words(account.tool))\" (\(took))")
            case .success(let reading):
                print("\(account.id): plan \(reading.plan ?? "-"), e-mail \(reading.email == nil ? "no" : "yes"), workspace \(reading.workspace == nil ? "no" : "yes") (\(took))")
                for w in reading.windows {
                    print("  \(w.label): used \(w.used), resets \(w.resetsAt.map { String(Int($0)) } ?? "-"), \(w.minutes.map { "\(Int($0)) min" } ?? "-")")
                }
            }
        }
        exit(0)
    }

    /// `--cursor-events-check <copy of a ledger> <yyyy-MM-dd> <yyyy-MM-dd>`: reads the usage events of those days with the API key
    /// and compares them, by day and model, with what the ledger holds of the same days. It writes nothing, and prints no id.
    private static func compareCursor(_ args: [String]) -> Int32 {
        struct File: Decodable { var cursor: CursorLedger? }
        guard args.count == 3, let data = FileManager.default.contents(atPath: args[0]), let held = (try? JSONDecoder().decode(File.self, from: data))?.cursor,
              let from = UsageScanner.date(of: args[1]), let to = UsageScanner.date(of: args[2]).map({ $0.addingTimeInterval(86400) }) else {
            print("needs a ledger that holds Cursor's events, and two days")
            return 2
        }
        // The last day only as far as the ledger goes.
        let end = min(to.timeIntervalSince1970, held.newestAt + 0.001)
        var read = CursorLedger(), rows = 0, reading = CursorKeyReading(.init(page: 1, cutoff: from.timeIntervalSince1970, to: end))
        while let page = reading.run?.page {
            switch CursorKeyEvents.ask(page, from: from.timeIntervalSince1970, to: end) {
            case .failure(let failure): print("page \(page): \(failure.rawValue)"); return 1
            case .success(let answer):
                guard answer.status == 200 else { print("page \(page): HTTP \(answer.status), \(answer.data.count) bytes"); return 1 }
                guard let found = CursorKeyEvents.parse(answer.data) else {
                    let keys = ((try? JSONSerialization.jsonObject(with: answer.data)) as? [String: Any])?.keys.sorted() ?? []
                    print("page \(page): another shape, with \(keys)"); return 1
                }
                if page == 1 { print("the service says \(found.total.map(String.init) ?? "-") events") }
                rows += found.rowCount
                if case .incomplete(let why) = reading.take(found) { print("page \(page): \(found.rowCount) rows. \(why)"); return 1 }
            }
        }
        read.merge(reading.found.filter { $0.time >= from.timeIntervalSince1970 && $0.time <= end }, cutoff: nil)
        print("\(rows) rows, \(read.events) different requests with use")
        // The same tokens, and the same cost to half a cent: sums of the same numbers in another order differ in their last digits.
        func same(_ a: TokenTally, _ b: TokenTally) -> Bool {
            (a.input, a.output, a.cacheRead, a.cacheWrite) == (b.input, b.output, b.cacheRead, b.cacheWrite) && abs(a.cost - b.cost) < 0.005
        }
        var different = 0
        let days = Set(read.byDay.keys).union(held.byDay.keys.filter { $0 >= args[1] && $0 <= args[2] }).sorted()
        for day in days {
            let old = held.byDay[day] ?? [:], new = read.byDay[day] ?? [:]
            for model in Set(old.keys).union(new.keys).sorted() {
                let a = old[model] ?? TokenTally(), b = new[model] ?? TokenTally()
                let isSame = same(a, b)
                if !isSame { different += 1 }
                print("\(isSame ? "same     " : "DIFFERENT") \(day) \(model): ledger \(a.total) tokens $\(String(format: "%.4f", a.cost)), key \(b.total) tokens $\(String(format: "%.4f", b.cost))")
            }
        }
        let inSpan = held.recent.filter { $0.value.time >= from.timeIntervalSince1970 && $0.value.time <= end }
        let known = inSpan.filter { read.recent[$0.key] != nil }, equal = known.filter { read.recent[$0.key]?.tally == $0.value.tally }
        print("identifiers: the ledger remembers \(inSpan.count) of these days; \(known.count) came again by key, \(equal.count) with the same numbers")
        print(different == 0 ? "all \(days.count) days the same" : "\(different) different")
        return different == 0 && known.count == inSpan.count ? 0 : 1
    }
}
