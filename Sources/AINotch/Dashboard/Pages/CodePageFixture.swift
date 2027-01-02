import Foundation
import NotchCore

/// Made-up lines for the page's pictures and checks; they go through the page's own `make`. "normal" is half a year with quiet
/// weekends, two weeks off and a busy December; "many" has more repositories than the list shows at once, and work in
/// temporary folders, one of them with commits of its own.
@MainActor
enum CodePageFixture {
    static let names = ["normal", "reading", "empty", "first", "nogit", "quiet"]
    static var clock: Double { ProductionFixture.clock }
    static let temporary = ["/private/tmp/try-one", "/tmp/try-two", "/private/var/folders/zz/T/try-three/repo"]
    static let repos = ["/work/atlas-app", "/work/atlas-api", "/work/design-kit", "/work/ai-notch", "/work/website", "/work/infra", "/work/docs"]

    static func state(_ name: String, query: String = "") -> CodePageState { var i = input(name); i.query = query; return CodePageState.make(i) }

    /// The same numbers every time.
    private struct Dice { var seed: UInt64; mutating func roll() -> Double { seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return Double(seed >> 33) / Double(1 << 31) } }

    static func input(_ name: String) -> CodePageState.Input {
        var i = CodePageState.Input(now: clock)
        if name == "reading" { i.isScanning = true; return i }
        if name == "empty" { return i }
        if name == "first" {
            i.lines = [UsageScanner.day(of: clock): [repos[0]: LineTally(added: 84, removed: 12, files: 6)]]
            return i
        }
        var dice = Dice(seed: 11)
        let calendar = Calendar(identifier: .gregorian), today = calendar.startOfDay(for: Date(timeIntervalSince1970: clock))
        for back in stride(from: 168, through: 0, by: -1) {
            guard let date = calendar.date(byAdding: .day, value: -back, to: today) else { continue }
            let day = UsageScanner.day(of: date.timeIntervalSince1970), weekday = calendar.component(.weekday, from: date), isWeekend = weekday == 1 || weekday == 7
            let isOff = (70...82).contains(back) || name == "quiet" && back < 34, grows = 1 - Double(back) / 210
            if isOff || isWeekend && dice.roll() < 0.72 || dice.roll() < 0.06 { continue }
            for (k, repo) in repos.enumerated() where dice.roll() < 0.72 - Double(k) * 0.09 {
                let added = Int(pow(dice.roll(), 1.8) * 2600 * grows / Double(k / 2 + 1) * (isWeekend ? 0.3 : 1)) + 6, removed = Int(Double(added) * (0.1 + dice.roll() * 0.4))
                i.lines[day, default: [:]][repo] = LineTally(added: added, removed: removed, files: added / 42 + 1)
                // Somebody else commits too, and not everything written is.
                if name != "nogit", dice.roll() < 0.8 { i.git[repo, default: [:]][day] = LineTally(added: Int(Double(added) * (0.5 + dice.roll())), removed: Int(Double(removed) * (0.5 + dice.roll())), files: added / 60 + 1) }
            }
            // A note outside any repository is in no sum of the repositories.
            i.lines[day, default: [:]][""] = LineTally(added: 40, removed: 0, files: 1)
        }
        if name != "nogit" { i.git[repos[6], default: [:]][UsageScanner.day(of: clock)] = LineTally(added: 31, removed: 4, files: 2) }
        if name == "many" {
            let day = UsageScanner.day(of: clock - 2 * 86_400)
            for k in 1...24 { i.lines[day, default: [:]]["/work/service-\(k)"] = LineTally(added: 900 - k * 30, removed: 40 + k, files: 30 - k) }
            for (k, folder) in temporary.enumerated() { i.lines[day, default: [:]][folder] = LineTally(added: 9000 - k * 1000, removed: 300, files: 60) }
            i.git[temporary[0]] = [day: LineTally(added: 20_000, removed: 10, files: 90)]
        }
        return i
    }
}
